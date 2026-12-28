// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/icons/tabler_icons.g.dart';
import '../reader/reader_controller.dart';
import 'annotation_lock.dart';
import 'annotation_toolbar.dart';
import 'annotation_tools.dart';
import 'lasso_input.dart';
import 'markup_menu.dart' show FloatingBarLayout;
import 'preset_style_panel.dart';

/// The lasso selection's pop-up (`05-ux-design.md` §7, "Lasso"): style
/// editing, 45° rotation snapping, copy, lock (FR-ANNO-008),
/// delete, bring forward and send back. Hidden while the selection is
/// dragged.
class LassoMenu extends StatelessWidget {
  const LassoMenu({
    super.key,
    required this.reader,
    required this.lasso,
    required this.tools,
    required this.apply,
  });

  final ReaderController reader;
  final LassoInput lasso;
  final AnnotationTools tools;
  final Future<void> Function(AnnotationCommand) apply;

  @override
  Widget build(BuildContext context) {
    // It follows the view only while it shows: listening to every repaint
    // all the time would rebuild it while the reader lays out.
    return ListenableBuilder(
      listenable: Listenable.merge([
        lasso.selection,
        lasso.dragging,
        tools.colourLabels,
      ]),
      builder: (context, _) {
        final selection = lasso.selection.value;
        if (selection == null || lasso.dragging.value) {
          return const SizedBox.shrink();
        }
        return FollowView(
          view: reader.repaint,
          builder: (context) => _menu(context, selection),
        );
      },
    );
  }

  /// The label of the selection's colour when every item has the same
  /// named colour (FR-MARK-011), or null.
  String? _sharedLabel(LassoSelection selection) {
    final colours = {
      for (final a in selection.annotations) (a.color ?? -1) & 0xFFFFFF,
    };
    if (colours.length != 1 || selection.annotations.first.color == null) {
      return null;
    }
    return tools.colourLabels.of(colours.single);
  }

  Widget _menu(BuildContext context, LassoSelection selection) {
    final anchor = _screenBounds(selection);
    if (anchor == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final colours = Theme.of(context).colorScheme;
    return CustomSingleChildLayout(
      delegate: FloatingBarLayout(
        anchor,
        MediaQuery.paddingOf(context),
        // Room for the rotation handle above the box.
        below: 0,
      ),
      child: withColourLabel(
        _sharedLabel(selection),
        key: const ValueKey('lasso-colour-label'),
        child: Material(
          key: const ValueKey('lasso-menu'),
          elevation: 4,
          borderRadius: BorderRadius.circular(24),
          color: colours.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(TablerIcons.palette),
                  tooltip: l10n.toolStyle,
                  onPressed: () => unawaited(
                    showLassoStylePanel(
                      context,
                      lasso: lasso,
                      apply: apply,
                      tools: tools,
                    ),
                  ),
                ),
                // Snapping is also in the lasso tool's options.
                ListenableBuilder(
                  listenable: tools,
                  builder: (context, _) => IconButton(
                    key: const ValueKey('lasso-snap'),
                    icon: const Icon(TablerIcons.angle),
                    tooltip: l10n.lassoRotationSnap,
                    isSelected: tools.lassoRotationSnap,
                    style: IconButton.styleFrom(
                      backgroundColor: tools.lassoRotationSnap
                          ? colours.secondaryContainer
                          : null,
                    ),
                    onPressed: () =>
                        tools.lassoRotationSnap = !tools.lassoRotationSnap,
                  ),
                ),
                IconButton(
                  icon: const Icon(TablerIcons.copy),
                  tooltip: l10n.selectionCopy,
                  onPressed: () {
                    tools.clipboard = List.unmodifiable(selection.annotations);
                    ScaffoldMessenger.maybeOf(
                      context,
                    )?.showSnackBar(SnackBar(content: Text(l10n.lassoCopied)));
                  },
                ),
                IconButton(
                  icon: const Icon(TablerIcons.stackForward),
                  tooltip: l10n.lassoBringForward,
                  onPressed: () => _reorder(selection, forward: true),
                ),
                IconButton(
                  icon: const Icon(TablerIcons.stackBackward),
                  tooltip: l10n.lassoSendBack,
                  onPressed: () => _reorder(selection, forward: false),
                ),
                IconButton(
                  icon: const Icon(TablerIcons.lock),
                  tooltip: l10n.annotationLock,
                  // The lasso never holds locked annotations: it lets go.
                  onPressed: () {
                    lasso.clear();
                    final command = lockCommand(
                      selection.annotations,
                      locked: true,
                      now: DateTime.now(),
                    );
                    if (command != null) unawaited(apply(command));
                  },
                ),
                IconButton(
                  icon: const Icon(TablerIcons.trash),
                  tooltip: l10n.markupDelete,
                  onPressed: () {
                    lasso.clear();
                    unawaited(apply(DeleteAnnotations(selection.annotations)));
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// One step up or down among Doxa's annotations on the page.
  void _reorder(LassoSelection selection, {required bool forward}) {
    final order = [
      for (final a in reader.annotations.page(selection.page).values)
        if (a.byDoxa) a.id,
    ];
    final ids = {for (final a in selection.annotations) a.id};
    final after = forward
        ? bringAnnotationsForward(order, ids)
        : sendAnnotationsBack(order, ids);
    if (listEquals(order, after)) return;
    unawaited(
      apply(
        ReorderAnnotations(
          pageIndex: selection.page,
          before: order,
          after: after,
        ),
      ),
    );
  }

  Rect? _screenBounds(LassoSelection selection) {
    Rect? bounds;
    for (final p in selection.box) {
      final rect = reader.documentRect(
        selection.page,
        PdfRect(p.x, p.y, p.x, p.y),
      );
      if (rect == null) return null;
      final point = (rect.topLeft - reader.offset) * reader.zoom;
      bounds = bounds == null
          ? Rect.fromLTWH(point.dx, point.dy, 0, 0)
          : bounds.expandToInclude(Rect.fromLTWH(point.dx, point.dy, 0, 0));
    }
    // Leave room above for the rotation handle.
    return bounds?.inflate(lassoHandleReachOnMenu);
  }
}

/// The menu keeps clear of the rotation handle above the box.
const lassoHandleReachOnMenu = 36.0;

/// "Paste" where a long press of the stylus asked for it (§7, "Lasso").
class PasteMenu extends StatelessWidget {
  const PasteMenu({
    super.key,
    required this.reader,
    required this.lasso,
    required this.tools,
    required this.apply,
  });

  final ReaderController reader;
  final LassoInput lasso;
  final AnnotationTools tools;
  final Future<void> Function(AnnotationCommand) apply;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: lasso.pasteAt,
      builder: (context, target, _) {
        if (target == null || tools.clipboard.isEmpty) {
          return const SizedBox.shrink();
        }
        return FollowView(
          view: reader.repaint,
          builder: (context) => _menu(context, target),
        );
      },
    );
  }

  Widget _menu(BuildContext context, PasteTarget target) {
    final rect = reader.documentRect(
      target.page,
      PdfRect(target.point.x, target.point.y, target.point.x, target.point.y),
    );
    if (rect == null) return const SizedBox.shrink();
    final at = (rect.topLeft - reader.offset) * reader.zoom;
    final l10n = AppLocalizations.of(context);
    return CustomSingleChildLayout(
      delegate: FloatingBarLayout(
        Rect.fromCenter(center: at, width: 1, height: 1),
        MediaQuery.paddingOf(context),
      ),
      child: Material(
        key: const ValueKey('paste-menu'),
        elevation: 4,
        borderRadius: BorderRadius.circular(24),
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        child: TextButton.icon(
          icon: const Icon(TablerIcons.clipboard),
          label: Text(l10n.lassoPaste),
          onPressed: () => _paste(target),
        ),
      ),
    );
  }

  /// The copied ink, notes, stamps, text boxes and shapes, new and centred
  /// on [target], then selected.
  void _paste(PasteTarget target) {
    final copied = tools.clipboard;
    lasso.pasteAt.value = null;
    var left = double.infinity, bottom = double.infinity;
    var right = double.negativeInfinity, top = double.negativeInfinity;
    for (final a in copied) {
      left = math.min(left, a.rect.left);
      bottom = math.min(bottom, a.rect.bottom);
      right = math.max(right, a.rect.right);
      top = math.max(top, a.rect.top);
    }
    final move = PdfAffine.translation(
      target.point.x - (left + right) / 2,
      target.point.y - (bottom + top) / 2,
    );
    final now = DateTime.now();
    final added = [
      for (final a in copied)
        switch (transformAnnotation(a, move)) {
          final InkAnnotation a => InkAnnotation(
            id: DoxaMarker.newId(),
            pageIndex: target.page,
            strokes: a.strokes,
            width: a.width,
            tool: a.tool,
            lineStyle: a.lineStyle,
            shape: a.shape,
            arrowTip: a.arrowTip,
            bothEnds: a.bothEnds,
            fill: a.fill,
            color: a.color,
            opacity: a.opacity,
            author: tools.author,
            modified: now,
            byDoxa: true,
          ),
          final TextNote a => TextNote(
            id: DoxaMarker.newId(),
            pageIndex: target.page,
            at: a.at,
            color: a.color,
            opacity: a.opacity,
            contents: a.contents,
            author: tools.author,
            modified: now,
            byDoxa: true,
          ),
          final StampAnnotation a => StampAnnotation(
            id: DoxaMarker.newId(),
            pageIndex: target.page,
            rect: a.rect,
            symbol: a.symbol,
            text: a.text,
            rotation: a.rotation,
            color: a.color,
            opacity: a.opacity,
            contents: a.contents,
            author: tools.author,
            modified: now,
            byDoxa: true,
          ),
          final TextBoxAnnotation a => TextBoxAnnotation(
            id: DoxaMarker.newId(),
            pageIndex: target.page,
            rect: a.rect,
            text: a.text,
            fontFamily: a.fontFamily,
            fontSize: a.fontSize,
            backgroundColor: a.backgroundColor,
            boxWidth: a.boxWidth,
            rotation: a.rotation,
            fallbackFonts: a.fallbackFonts,
            color: a.color,
            opacity: a.opacity,
            author: tools.author,
            modified: now,
            byDoxa: true,
          ),
          final ShapeAnnotation a => ShapeAnnotation(
            id: DoxaMarker.newId(),
            pageIndex: target.page,
            kind: a.kind,
            rect: a.rect,
            width: a.width,
            fill: a.fill,
            lineStyle: a.lineStyle,
            color: a.color,
            opacity: a.opacity,
            contents: a.contents,
            author: tools.author,
            modified: now,
            byDoxa: true,
          ),
          _ => null,
        },
    ].nonNulls.toList();
    unawaited(
      apply(AddAnnotations(added))
          .then((_) => lasso.select(target.page, added)),
    );
  }
}

double? _lineWidth(Annotation a) => switch (a) {
  InkAnnotation(:final width) || ShapeAnnotation(:final width) => width,
  _ => null,
};

Annotation _withLineWidth(Annotation a, double width) {
  switch (a) {
    case InkAnnotation():
      return a.width == width ? a : a.copyWith(width: width);
    case ShapeAnnotation():
      // A wider outline would cover the whole interior.
      final rect = a.rect.normalized();
      final limit = math.min(rect.width, rect.height) / 2;
      final next = math.min(width, limit);
      return next <= 0 || next == a.width ? a : a.copyWith(width: next);
    default:
      return a;
  }
}

InkLineStyle? _lineStyle(Annotation a) => switch (a) {
  InkAnnotation(:final lineStyle) ||
  ShapeAnnotation(:final lineStyle) => lineStyle,
  _ => null,
};

bool _hasFill(Annotation a) =>
    a is ShapeAnnotation || a is InkAnnotation && a.shape == InkShape.polygon;

Annotation _withColour(Annotation a, {int? colour, double? opacity}) =>
    switch (a) {
      InkAnnotation() => a.copyWith(color: colour, opacity: opacity),
      ShapeAnnotation() => a.copyWith(color: colour, opacity: opacity),
      TextNote() => a.copyWith(color: colour, opacity: opacity),
      StampAnnotation() => a.copyWith(color: colour, opacity: opacity),
      TextBoxAnnotation() => a.copyWith(color: colour, opacity: opacity),
      _ => a,
    };

/// Edits the shared style of the selection (§7, "Lasso").
Future<void> showLassoStylePanel(
  BuildContext context, {
  required LassoInput lasso,
  required Future<void> Function(AnnotationCommand) apply,
  StudyColourLabels? colourLabels,
  AnnotationTools? tools,
}) {
  final l10n = AppLocalizations.of(context);
  final labels = colourLabels ?? tools?.colourLabels;
  const prefix = 'lasso-';
  var pending = Future<void>.value();
  void change(Annotation Function(Annotation) edit, {int? colour}) {
    pending = pending.whenComplete(() async {
      final selection = lasso.selection.value;
      if (selection == null) return;
      final commands = <UpdateAnnotation>[];
      final now = DateTime.now();
      final after = [
        for (final before in selection.annotations)
          _editStyle(before, edit, now, commands),
      ];
      if (commands.isEmpty) return;
      await apply(CommandGroup(commands));
      if (lasso.selection.value == selection) {
        lasso.select(selection.page, after);
      }
      if (colour != null) tools?.rememberColour(colour);
    });
  }

  final panel = ListenableBuilder(
    listenable: Listenable.merge([lasso.selection, tools]),
    builder: (context, _) {
      final selection = lasso.selection.value;
      if (selection == null) return const SizedBox.shrink();
      final annotations = selection.annotations;
      final first = annotations.first;
      final width = annotations.map(_lineWidth).nonNulls.firstOrNull;
      final style = annotations.map(_lineStyle).nonNulls.firstOrNull;
      final fillable = annotations.where(_hasFill).firstOrNull;
      final fill = switch (fillable) {
        InkAnnotation(:final fill) || ShapeAnnotation(:final fill) => fill,
        _ => null,
      };
      // Notes and highlighter ink share the study palette.
      final highlights = annotations.every(
        (a) =>
            a is TextNote ||
            (a is InkAnnotation && a.tool == InkTool.highlighter),
      );
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.toolStyle,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            StyleColourSection(
              keyPrefix: prefix,
              highlights: highlights,
              selected: 0xFF000000 | (first.color ?? 0),
              labels: labels,
              recent: tools?.recentColours ?? const [],
              onPick: (swatch) => change(
                (a) => _withColour(a, colour: swatch & 0xFFFFFF),
                colour: swatch,
              ),
            ),
            if (width != null)
              StyleValueSlider.width(
                keyPrefix: prefix,
                value: width,
                range:
                    (highlights
                            ? AnnotationTool.highlighterPen
                            : AnnotationTool.pen)
                        .widthRange,
                commitOnRelease: true,
                onChanged: (value) => change((a) => _withLineWidth(a, value)),
              ),
            StyleValueSlider.opacity(
              keyPrefix: prefix,
              value: first.opacity,
              commitOnRelease: true,
              onChanged: (value) =>
                  change((a) => _withColour(a, opacity: value)),
            ),
            if (style != null) ...[
              const SizedBox(height: 16),
              Text(
                l10n.toolStyleLineStyle,
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 8),
              lineStyleButton(
                l10n,
                keyPrefix: prefix,
                selected: style,
                onChanged: (value) => change(
                  (a) => switch (a) {
                    InkAnnotation() => a.copyWith(lineStyle: value),
                    ShapeAnnotation() => a.copyWith(lineStyle: value),
                    _ => a,
                  },
                ),
              ),
            ],
            if (fillable != null)
              StyleFillSection(
                keyPrefix: 'lasso-fill-',
                fill: fill == null ? null : 0xFF000000 | fill,
                labels: labels,
                onPick: (swatch) {
                  final rgb = swatch == null ? null : swatch & 0xFFFFFF;
                  change(
                    (a) => switch (a) {
                      InkAnnotation(shape: InkShape.polygon) => a.copyWith(
                        fill: () => rgb,
                      ),
                      ShapeAnnotation() => a.copyWith(fill: () => rgb),
                      _ => a,
                    },
                  );
                },
              ),
          ],
        ),
      );
    },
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

Annotation _editStyle(
  Annotation before,
  Annotation Function(Annotation) edit,
  DateTime now,
  List<UpdateAnnotation> commands,
) {
  final edited = edit(before);
  if (edited == before) return before;
  final after = touched(edited, now);
  commands.add(UpdateAnnotation(before: before, after: after));
  return after;
}

/// Rebuilds [builder] when [view] changes (the reader's repaints), as a
/// [ListenableBuilder] would, but never during a build: the reader resizes
/// while it is laid out (entering full screen, for one), and a rebuild then
/// would leave this widget broken on screen, showing a stale menu.
class FollowView extends StatefulWidget {
  const FollowView({super.key, required this.view, required this.builder});

  final Listenable view;
  final WidgetBuilder builder;

  @override
  State<FollowView> createState() => _FollowViewState();
}

class _FollowViewState extends State<FollowView> {
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    widget.view.addListener(_changed);
  }

  @override
  void didUpdateWidget(FollowView old) {
    super.didUpdateWidget(old);
    if (old.view != widget.view) {
      old.view.removeListener(_changed);
      widget.view.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.view.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase != SchedulerPhase.persistentCallbacks) {
      setState(() {});
      return;
    }
    if (_scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// [child], a floating menu, under a small tag with [label], the name of
/// its colour (FR-MARK-011), at its start: the tag keeps the menu as wide
/// as without it (maintainer decision 2026-12-12). Without a label, the
/// menu alone.
Widget withColourLabel(
  String? label, {
  required Key key,
  required Widget child,
}) {
  if (label == null) return child;
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ColourLabelTag(label, key: key),
      const SizedBox(height: 6),
      child,
    ],
  );
}

/// The name of a colour above a floating menu (FR-MARK-011).
class ColourLabelTag extends StatelessWidget {
  const ColourLabelTag(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 240),
      child: Material(
        elevation: 4,
        borderRadius: BorderRadius.circular(12),
        color: theme.colorScheme.surfaceContainerHigh,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelLarge,
          ),
        ),
      ),
    );
  }
}
