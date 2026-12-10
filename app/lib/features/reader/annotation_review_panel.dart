// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:doxa_core/doxa_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/icons/tabler_icons.g.dart';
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
  ReviewKind.note => TablerIcons.message,
  ReviewKind.rectangle => TablerIcons.square,
  ReviewKind.ellipse => TablerIcons.oval,
  ReviewKind.other => TablerIcons.note,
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
  ReviewKind.note => l10n.reviewKindNote,
  ReviewKind.rectangle => l10n.reviewKindRectangle,
  ReviewKind.ellipse => l10n.reviewKindEllipse,
  ReviewKind.other => l10n.reviewKindOther,
};

/// The Annotations tab of the side panel (FR-ANNO-003, UX §7 "Review"):
/// every annotation of the document, grouped by page, with filter chips
/// (colour, type, author) and an order (page or date). It loads the
/// pages it has not seen in the background and follows edits, undo and
/// redo. A tap shows the annotation.
class AnnotationReviewPanel extends StatefulWidget {
  const AnnotationReviewPanel({
    super.key,
    required this.controller,
    required this.onShow,
    this.colourLabels = const {},
  });

  final ReaderController controller;

  /// Shows [Annotation] in the reader and opens its menu.
  final ValueChanged<Annotation> onShow;

  /// Colour labels (FR-MARK-011) by colour, 0xRRGGBB.
  final Map<int, String> colourLabels;

  @override
  State<AnnotationReviewPanel> createState() => _AnnotationReviewPanelState();
}

class _AnnotationReviewPanelState extends State<AnnotationReviewPanel> {
  ReviewFilter _filter = const ReviewFilter();
  ReviewOrder _order = ReviewOrder.page;
  bool _filtering = false;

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
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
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
    return ListTile(
      key: ValueKey('review-row-${a.id}'),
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
      trailing: Text(
        widget.controller.pageLabel(a.pageIndex),
        style: theme.textTheme.labelMedium,
      ),
      onTap: () => widget.onShow(a),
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
