// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:doxa_core/doxa_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/icons/tabler_icons.g.dart';
import '../annotate/annotation_lock.dart';
import '../annotate/preset_style_panel.dart';
import 'annotation_layer.dart' show defaultAnnotationColor;
import 'reader_controller.dart';

/// The contrast below which a row's icon and ink get an outline: the
/// WCAG minimum for icons and graphics.
const reviewMinContrast = 3.0;

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// The outline a row's icon or ink of [colour] gets on [background], or
/// null when it stands out on its own. The annotation keeps its real
/// colour; the outline is [contrasting] (the panel's text colour), so
/// black ink at night and a pale yellow by day still show (maintainer
/// decision 2026-12-10).
Color? reviewOutline(Color colour, Color background, Color contrasting) =>
    _contrast(colour.withValues(alpha: 1), background) >= reviewMinContrast
    ? null
    : contrasting;

/// The icon of a review row of [kind].
IconData reviewKindIcon(ReviewKind kind) => switch (kind) {
  ReviewKind.highlight => TablerIcons.highlight,
  ReviewKind.underline => TablerIcons.underline,
  ReviewKind.strikeout => TablerIcons.strikethrough,
  ReviewKind.squiggly => TablerIcons.waveSine,
  ReviewKind.areaHighlight => TablerIcons.squareRounded,
  ReviewKind.ink => TablerIcons.pencil,
  ReviewKind.line => TablerIcons.line,
  ReviewKind.arrow => TablerIcons.arrowNarrowRight,
  ReviewKind.polygon => TablerIcons.square,
  ReviewKind.polyline => TablerIcons.line,
  ReviewKind.note => TablerIcons.message,
  ReviewKind.rectangle => TablerIcons.square,
  ReviewKind.ellipse => TablerIcons.oval,
  ReviewKind.stamp => TablerIcons.certificate,
  ReviewKind.other => TablerIcons.note,
  ReviewKind.textBox => TablerIcons.textSize,
};

/// The name of [kind], for its chip and for screen readers.
String reviewKindName(AppLocalizations l10n, ReviewKind kind) => switch (kind) {
  ReviewKind.highlight => l10n.reviewKindHighlight,
  ReviewKind.underline => l10n.reviewKindUnderline,
  ReviewKind.strikeout => l10n.reviewKindStrikeout,
  ReviewKind.squiggly => l10n.reviewKindSquiggly,
  ReviewKind.areaHighlight => l10n.reviewKindAreaHighlight,
  ReviewKind.ink => l10n.reviewKindInk,
  ReviewKind.line => l10n.reviewKindLine,
  ReviewKind.arrow => l10n.reviewKindArrow,
  ReviewKind.polygon => l10n.reviewKindPolygon,
  ReviewKind.polyline => l10n.reviewKindPolyline,
  ReviewKind.note => l10n.reviewKindNote,
  ReviewKind.rectangle => l10n.reviewKindRectangle,
  ReviewKind.ellipse => l10n.reviewKindEllipse,
  ReviewKind.stamp => l10n.reviewKindStamp,
  ReviewKind.other => l10n.reviewKindOther,
  ReviewKind.textBox => l10n.reviewKindTextBox,
};

/// The Annotations tab of the side panel (FR-ANNO-003, UX §7 "Review"):
/// every annotation of the document, grouped by page, with filter chips
/// (colour, type, author) and an order (page or date). It loads the
/// pages it has not seen in the background and follows edits, undo and
/// redo. A tap shows the annotation. A long press on one of Doxa's own
/// starts a multiple selection, which is deleted, recoloured, locked or
/// unlocked in one undo step.
class AnnotationReviewPanel extends StatefulWidget {
  const AnnotationReviewPanel({
    super.key,
    required this.controller,
    required this.onShow,
    this.apply,
    this.onExport,
    this.colourLabels = const {},
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final ReaderController controller;

  /// Shows [Annotation] in the reader and opens its menu.
  final ValueChanged<Annotation> onShow;

  /// Records an edit; null when the document takes none (read only), and
  /// then nothing can be selected.
  final Future<void> Function(AnnotationCommand)? apply;

  /// Exports the selected annotations (FR-ANNO-005); null where the
  /// platform cannot.
  final ValueChanged<List<Annotation>>? onExport;

  final DateTime Function() clock;

  /// Colour labels (FR-MARK-011) by colour, 0xRRGGBB.
  final Map<int, String> colourLabels;

  @override
  State<AnnotationReviewPanel> createState() => _AnnotationReviewPanelState();
}

class _AnnotationReviewPanelState extends State<AnnotationReviewPanel> {
  ReviewFilter _filter = const ReviewFilter();
  ReviewOrder _order = ReviewOrder.page;
  bool _filtering = false;

  /// The selected annotations by page and id; empty outside a selection.
  final _selected = <({int page, String id})>{};

  static ({int page, String id}) _keyOf(Annotation a) =>
      (page: a.pageIndex, id: a.id);

  /// Whether [a] can join a selection: Doxa's own, in an editable document.
  bool _selectable(Annotation a) => widget.apply != null && a.byDoxa;

  void _toggle(Annotation a) => setState(() {
    if (!_selected.remove(_keyOf(a))) _selected.add(_keyOf(a));
  });

  /// The selected annotations as they are now.
  List<Annotation> _selection() => [
    for (final key in _selected)
      ?widget.controller.annotations.page(key.page)[key.id],
  ];

  Future<void> _delete(List<Annotation> selection) async {
    // A lock refuses deletion: locked ones stay, and stay selected.
    final open = [
      for (final a in selection)
        if (!a.isLocked) a,
    ];
    if (open.isEmpty) return;
    setState(() => _selected.removeAll(open.map(_keyOf)));
    await widget.apply!(DeleteAnnotations(open));
  }

  Future<void> _setLocked(List<Annotation> selection, bool locked) async {
    final command = lockCommand(selection, locked: locked, now: widget.clock());
    if (command != null) await widget.apply!(command);
  }

  Future<void> _recolour(List<Annotation> selection, int argb) async {
    final rgb = argb & 0xFFFFFF;
    final now = widget.clock();
    final changes = [
      for (final a in selection)
        if (!a.isLocked && a.color != rgb)
          UpdateAnnotation(
            before: a,
            after: switch (a) {
              final TextMarkup m => m.copyWith(color: rgb, modified: now),
              final InkAnnotation i => i.copyWith(color: rgb, modified: now),
              final TextNote n => n.copyWith(color: rgb, modified: now),
              final ShapeAnnotation s => s.copyWith(color: rgb, modified: now),
              final StampAnnotation s => s.copyWith(color: rgb, modified: now),
              final TextBoxAnnotation b => b.copyWith(
                color: rgb,
                modified: now,
              ),
              _ => a,
            },
          ),
    ];
    if (changes.isEmpty) return;
    await widget.apply!(
      changes.length == 1 ? changes.single : CommandGroup(changes),
    );
  }

  Future<void> _pickColour(List<Annotation> selection) {
    // Markups, highlighter ink and notes take the highlighter colours, as
    // their presets do; pen ink and shapes the line colours.
    final highlights = selection.every(
      (a) => switch (a) {
        TextMarkup() || TextNote() => true,
        final InkAnnotation ink => ink.tool == InkTool.highlighter,
        _ => false,
      },
    );
    final first = selection.first.color;
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      // Clear of the system's navigation bar, as the other style sheets.
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: ColourSwatches(
            colours: presetSwatchesFor(highlights: highlights),
            selected: first == null ? 0 : 0xFF000000 | first,
            onPick: (argb) {
              Navigator.of(context).pop();
              unawaited(_recolour(selection, argb));
            },
          ),
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    unawaited(widget.controller.loadAllAnnotations());
  }

  /// [values] with [value] added or taken away; null (no condition) when
  /// that leaves it empty.
  static Set<T>? _toggled<T>(Set<T>? values, T value) {
    final next = {...?values};
    if (!next.remove(value)) next.add(value);
    return next.isEmpty ? null : next;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final controller = widget.controller;
    return ValueListenableBuilder<int>(
      valueListenable: controller.annotationsChanged,
      builder: (context, _, _) {
        final all = controller.annotations.all.where(isReviewed).toList();
        final loading =
            controller.annotations.loadedPages < controller.info.pageCount;
        final facets = reviewFacets(all, colourLabels: widget.colourLabels);
        final groups = reviewGroups(
          all,
          filter: _filter,
          order: _order,
          colourLabels: widget.colourLabels,
        );
        // Rows that went away (deleted, or undone) leave the selection.
        _selected.removeWhere(
          (key) => controller.annotations.page(key.page)[key.id] == null,
        );
        final shown = {
          for (final group in groups)
            for (final a in group.items)
              if (_selectable(a)) _keyOf(a),
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_selected.isNotEmpty)
              _selectionBar(l10n, _selection(), shown)
            else
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  IconButton(
                    icon: const Icon(TablerIcons.filter),
                    tooltip: l10n.reviewFilter,
                    isSelected: _filtering || !_filter.isEmpty,
                    onPressed: all.isEmpty
                        ? null
                        : () => setState(() => _filtering = !_filtering),
                  ),
                  PopupMenuButton<ReviewOrder>(
                    icon: const Icon(TablerIcons.arrowsSort),
                    tooltip: l10n.reviewSort,
                    initialValue: _order,
                    onSelected: (order) => setState(() => _order = order),
                    itemBuilder: (context) => [
                      CheckedPopupMenuItem(
                        value: ReviewOrder.page,
                        checked: _order == ReviewOrder.page,
                        child: Text(l10n.reviewOrderPage),
                      ),
                      CheckedPopupMenuItem(
                        value: ReviewOrder.date,
                        checked: _order == ReviewOrder.date,
                        child: Text(l10n.reviewOrderDate),
                      ),
                    ],
                  ),
                ],
              ),
            if (_filtering && all.isNotEmpty) _chips(l10n, facets),
            if (loading) const LinearProgressIndicator(minHeight: 2),
            const Divider(height: 1),
            Expanded(child: _list(l10n, all, groups, loading)),
          ],
        );
      },
    );
  }

  /// The selection's count and actions, in place of the header's tools.
  Widget _selectionBar(
    AppLocalizations l10n,
    List<Annotation> selection,
    Set<({int page, String id})> shown,
  ) {
    final anyOpen = selection.any((a) => !a.isLocked);
    return Row(
      key: const ValueKey('review-selection-bar'),
      children: [
        IconButton(
          icon: const Icon(TablerIcons.x),
          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          onPressed: () => setState(_selected.clear),
        ),
        Expanded(
          child: Text(
            l10n.reviewSelected(selection.length),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        IconButton(
          icon: const Icon(TablerIcons.checks),
          tooltip: l10n.selectAll,
          onPressed: _selected.containsAll(shown)
              ? null
              : () => setState(() => _selected.addAll(shown)),
        ),
        IconButton(
          icon: const Icon(TablerIcons.palette),
          tooltip: l10n.toolStyleColour,
          onPressed: anyOpen ? () => _pickColour(selection) : null,
        ),
        IconButton(
          icon: const Icon(TablerIcons.trash),
          tooltip: l10n.markupDelete,
          onPressed: anyOpen ? () => _delete(selection) : null,
        ),
        // The rarer actions, so the bar fits the docked panel (#242).
        PopupMenuButton<VoidCallback>(
          key: const ValueKey('review-selection-more'),
          icon: const Icon(TablerIcons.dotsVertical),
          tooltip: l10n.readerMoreOptions,
          onSelected: (action) => action(),
          itemBuilder: (_) => [
            // Lock while any is unlocked, as the lasso does; unlock
            // otherwise.
            if (anyOpen)
              PopupMenuItem(
                value: () => _setLocked(selection, true),
                child: ListTile(
                  leading: const Icon(TablerIcons.lock),
                  title: Text(l10n.annotationLock),
                ),
              )
            else
              PopupMenuItem(
                value: () => _setLocked(selection, false),
                child: ListTile(
                  leading: const Icon(TablerIcons.lockOpen),
                  title: Text(l10n.annotationUnlock),
                ),
              ),
            if (widget.onExport case final export?)
              PopupMenuItem(
                value: () => export(selection),
                child: ListTile(
                  leading: const Icon(TablerIcons.fileExport),
                  title: Text('${l10n.exportAnnotations}…'),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _chips(AppLocalizations l10n, ReviewFacets facets) {
    final chips = <Widget>[
      for (final rgb in facets.colours)
        FilterChip(
          key: ValueKey('review-colour-$rgb'),
          avatar: Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              color: Color(0xFF000000 | rgb),
              shape: BoxShape.circle,
              // The real colour, outlined so a pale or dark one still
              // shows on the chip.
              border: Border.all(color: Theme.of(context).colorScheme.outline),
            ),
          ),
          label: Text(widget.colourLabels[rgb] ?? _hex(rgb)),
          selected: _filter.colours?.contains(rgb) ?? false,
          onSelected: (_) => setState(
            () => _filter = _withColours(_toggled(_filter.colours, rgb)),
          ),
        ),
      if (facets.kinds.length > 1)
        for (final kind in facets.kinds)
          FilterChip(
            key: ValueKey('review-kind-${kind.name}'),
            avatar: Icon(reviewKindIcon(kind), size: 18),
            label: Text(reviewKindName(l10n, kind)),
            selected: _filter.kinds?.contains(kind) ?? false,
            onSelected: (_) => setState(
              () => _filter = _withKinds(_toggled(_filter.kinds, kind)),
            ),
          ),
      if (facets.authors.length > 1)
        for (final author in facets.authors)
          FilterChip(
            avatar: const Icon(TablerIcons.user, size: 18),
            label: Text(author ?? l10n.reviewNoAuthor),
            selected: _filter.authors?.contains(author) ?? false,
            onSelected: (_) => setState(
              () => _filter = _withAuthors(_toggled(_filter.authors, author)),
            ),
          ),
      if (!_filter.isEmpty)
        ActionChip(
          avatar: const Icon(TablerIcons.filterOff, size: 18),
          label: Text(l10n.reviewClearFilters),
          onPressed: () => setState(() => _filter = const ReviewFilter()),
        ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Wrap(spacing: 6, runSpacing: 6, children: chips),
    );
  }

  ReviewFilter _withColours(Set<int>? colours) =>
      _filter.copyWith(colours: colours, clearColours: colours == null);

  ReviewFilter _withKinds(Set<ReviewKind>? kinds) =>
      _filter.copyWith(kinds: kinds, clearKinds: kinds == null);

  ReviewFilter _withAuthors(Set<String?>? authors) =>
      _filter.copyWith(authors: authors, clearAuthors: authors == null);

  static String _hex(int rgb) =>
      '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';

  Widget _list(
    AppLocalizations l10n,
    List<Annotation> all,
    List<ReviewGroup> groups,
    bool loading,
  ) {
    if (groups.isEmpty) {
      if (loading) return const SizedBox.shrink();
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            all.isEmpty ? l10n.reviewEmpty : l10n.reviewNoMatches,
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    // Headers and rows in one lazy list: thousands of annotations stay
    // smooth, as only the rows on screen are built.
    final entries = <Object>[
      for (final group in groups) ...[group.page, ...group.items],
    ];
    return ListView.builder(
      key: const ValueKey('review-list'),
      itemCount: entries.length,
      itemBuilder: (context, index) => switch (entries[index]) {
        final int page => _header(l10n, page),
        final Annotation a => _row(l10n, a),
        _ => const SizedBox.shrink(),
      },
    );
  }

  Widget _header(AppLocalizations l10n, int page) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 4),
    child: Text(
      l10n.bookmarkPageLabel(widget.controller.pageLabel(page)),
      style: Theme.of(context).textTheme.labelLarge
          ?.copyWith(color: Theme.of(context).colorScheme.primary),
    ),
  );

  Widget _row(AppLocalizations l10n, Annotation a) {
    final theme = Theme.of(context);
    final kind = reviewKind(a);
    final colour = Color(0xFF000000 | (a.color ?? defaultAnnotationColor));
    final outline = reviewOutline(
      colour,
      theme.colorScheme.surface,
      theme.colorScheme.onSurface,
    );
    final excerpt = reviewExcerpt(a);
    final note = reviewNote(a);
    final label = a.color == null
        ? null
        : widget.colourLabels[a.color! & 0xFFFFFF];
    final body = <Widget>[
      if (excerpt != null)
        Text(excerpt, maxLines: 2, overflow: TextOverflow.ellipsis)
      else if (a case final InkAnnotation ink)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SizedBox(
            width: 96,
            height: 40,
            child: CustomPaint(
              painter: _InkThumbnail(ink, colour, outline: outline),
            ),
          ),
        ),
      if (note != null)
        Text(
          note,
          maxLines: excerpt == null && a is! InkAnnotation ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontStyle: FontStyle.italic,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      if (label != null)
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
    ];
    final selecting = _selected.isNotEmpty;
    final selected = _selected.contains(_keyOf(a));
    return ListTile(
      key: ValueKey('review-row-${a.id}'),
      selected: selected,
      selectedTileColor: theme.colorScheme.secondaryContainer,
      selectedColor: theme.colorScheme.onSecondaryContainer,
      leading: Icon(
        reviewKindIcon(kind),
        color: colour,
        semanticLabel: reviewKindName(l10n, kind),
        // A thin outline drawn as tight shadows on every side.
        shadows: outline == null
            ? null
            : [
                for (final offset in const [
                  Offset(1, 0),
                  Offset(-1, 0),
                  Offset(0, 1),
                  Offset(0, -1),
                ])
                  Shadow(color: outline, offset: offset, blurRadius: 0.5),
              ],
      ),
      title: body.isEmpty
          ? Text(reviewKindName(l10n, kind))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: body,
            ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (a.isLocked)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 4),
              child: Icon(
                TablerIcons.lock,
                size: 16,
                semanticLabel: l10n.reviewLocked,
              ),
            ),
          Text(
            widget.controller.pageLabel(a.pageIndex),
            style: theme.textTheme.labelMedium,
          ),
        ],
      ),
      onTap: !selecting
          ? () => widget.onShow(a)
          : _selectable(a)
          ? () => _toggle(a)
          : null,
      onLongPress: _selectable(a) ? () => _toggle(a) : null,
    );
  }
}

/// A small picture of [ink]'s strokes, fitted into the box.
class _InkThumbnail extends CustomPainter {
  _InkThumbnail(this.ink, this.colour, {this.outline});

  final InkAnnotation ink;
  final Color colour;

  /// Drawn under the strokes, wider, when they would not stand out.
  final Color? outline;

  @override
  void paint(Canvas canvas, Size size) {
    final r = ink.rect.normalized();
    final w = r.right - r.left, h = r.top - r.bottom;
    if (w <= 0 && h <= 0) return;
    final scale = [
      if (w > 0) size.width / w,
      if (h > 0) size.height / h,
    ].reduce((a, b) => a < b ? a : b);
    final dx = (size.width - w * scale) / 2;
    final dy = (size.height - h * scale) / 2;
    // PDF y grows upwards; the thumbnail's grows downwards.
    Offset at(PdfPoint p) =>
        Offset(dx + (p.x - r.left) * scale, dy + (r.top - p.y) * scale);
    final paint = Paint()
      // Opaque, as a faint highlighter stroke would not show at this size.
      ..color = colour
      ..style = PaintingStyle.stroke
      ..strokeWidth = (ink.width * scale).clamp(1.0, 3.0)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final paths = [
      for (final stroke in ink.strokes)
        (
          points: stroke.points.map(at).toList(),
          path: Path()..addPolygon(stroke.points.map(at).toList(), false),
        ),
    ];
    void draw(Paint paint) {
      for (final (:points, :path) in paths) {
        if (points.length == 1) {
          canvas.drawPoints(ui.PointMode.points, points, paint);
        } else {
          canvas.drawPath(path, paint);
        }
      }
    }

    if (outline case final outline?) {
      draw(
        Paint.from(paint)
          ..color = outline
          ..strokeWidth = paint.strokeWidth + 2,
      );
    }
    draw(paint);
  }

  @override
  bool shouldRepaint(_InkThumbnail old) =>
      old.ink != ink || old.colour != colour || old.outline != outline;
}
