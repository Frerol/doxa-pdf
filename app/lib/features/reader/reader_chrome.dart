// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/icons/tabler_icons.g.dart';
import '../library/favorite_button.dart';
import '../library/library_database.dart';
import '../library/library_repository.dart';
import 'annotation_session.dart';
import 'reader_bookmarks.dart';
import 'reader_controller.dart';
import 'reader_geometry.dart';

/// Toggles a bookmark on the page shown in the indicator (FR-BOOK-001).
class ReaderBookmarkButton extends StatelessWidget {
  const ReaderBookmarkButton({
    super.key,
    required this.controller,
    required this.actions,
    required this.bookmarks,
  });

  final ReaderController controller;
  final ReaderBookmarks actions;
  final Map<int, BookmarkRow>? bookmarks;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return _ViewBuilder(
      listenable: Listenable.merge([controller.page, controller.repaint]),
      builder: (context, _) {
        // A two-page spread counts as one place: the ribbon is filled when
        // either page has a bookmark; a tap bookmarks its first page, or
        // takes the spread's bookmarks away (maintainer decision
        // 2026-12-09).
        final pages = shownPages(controller);
        final marked = [for (final page in pages) ?bookmarks?[page]];
        final page = marked.firstOrNull?.pageIndex ?? pages.first;
        return Tooltip(
          message: marked.isEmpty ? l10n.bookmarkAdd : l10n.bookmarkRemove,
          triggerMode: TooltipTriggerMode.manual,
          child: IconButton(
            icon: const Icon(TablerIcons.bookmark),
            selectedIcon: const Icon(TablerIconsFilled.bookmark),
            isSelected: marked.isNotEmpty,
            onPressed: bookmarks == null
                ? null
                : () async {
                    if (marked.isEmpty) {
                      return actions.toggle(context, page, false);
                    }
                    for (final bookmark in marked) {
                      await actions.remove(context, bookmark.pageIndex);
                      if (!context.mounted) return;
                    }
                  },
            onLongPress: bookmarks == null
                ? null
                : () => actions.editName(context, page, marked.firstOrNull),
          ),
        );
      },
    );
  }
}

/// The reader's controls over the page area (UX §7 "Page indicator,
/// scrubber and history", #109): the page indicator at the top left, the
/// scrubber grip on the bottom edge (the right edge when scrolling
/// vertically) and the back/forward control at the bottom left. They are
/// children of the page area's [Stack], so they follow its size, for
/// example when the side panel docks.
List<Widget> readerChrome({
  required ReaderController controller,
  required VoidCallback onGoToPage,
}) => [
  // Clear of the system bars and the tablet's taskbar, which can sit over
  // the bottom of the page area.
  Positioned.fill(
    child: SafeArea(
      top: false,
      child: Stack(
        children: [
          if (controller.info.pageCount > 1)
            Positioned.fill(child: ReaderScrubber(controller: controller)),
          Positioned(
            left: 8,
            bottom: ReaderScrubber.thickness + 8,
            child: ReaderHistoryControl(controller: controller),
          ),
        ],
      ),
    ),
  ),
];

/// The page indicator at the top left of the page area. It stays when the
/// bars hide and in full screen (maintainer decision 2026-11-30, #222),
/// below anything drawn over the page there: the system bars, the display
/// cutout, and the tool row (it adds its size to the padding).
Widget readerPageIndicator({
  required ReaderController controller,
  required VoidCallback onGoToPage,
  Set<int> bookmarkedPages = const {},
}) => Positioned.fill(
  child: Builder(
    builder: (context) {
      final padding = MediaQuery.paddingOf(context);
      return Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: EdgeInsets.only(
            left: padding.left + 8,
            top: padding.top + 8,
          ),
          child: ReaderPageIndicator(
            controller: controller,
            onPressed: onGoToPage,
            bookmarkedPages: bookmarkedPages,
          ),
        ),
      );
    },
  ),
);

/// The pages on screen: the page, or every page of the spread in paged
/// layouts, in reading order.
List<int> shownPages(ReaderController controller) {
  final layout = controller.layout;
  if (layout == null || !layout.paged) return [controller.page.value];
  final pages = layout.pagesOf(controller.currentSpread);
  return pages.isEmpty ? [controller.page.value] : (List.of(pages)..sort());
}

/// The page or the last page of the spread on screen.
int shownPage(ReaderController controller) {
  final layout = controller.layout;
  if (layout == null || !layout.paged) return controller.page.value;
  final pages = layout.pagesOf(controller.currentSpread);
  return pages.isEmpty ? controller.page.value : pages.last;
}

/// "iv (4 / 120)" when the page has a label, else "4 / 120".
String pageIndicatorText(
  AppLocalizations l10n,
  ReaderController controller,
  int page,
) {
  final count = controller.info.pageCount;
  final label = controller.info.pageLabels[page];
  return label == null || label == '${page + 1}'
      ? l10n.pageOfCount(page + 1, count)
      : l10n.pageLabelOfCount(label, page + 1, count);
}

/// The page on screen with its label (FR-VIEW-014); a tap opens "Go to
/// page". A plain strip at fit in paged layouts, a floating pill when
/// zoomed in or scrolling continuously.
class ReaderPageIndicator extends StatelessWidget {
  const ReaderPageIndicator({
    super.key,
    required this.controller,
    required this.onPressed,
    this.bookmarkedPages = const {},
  });

  final ReaderController controller;
  final VoidCallback onPressed;
  final Set<int> bookmarkedPages;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return _ViewBuilder(
      // Only this label rebuilds while the view moves.
      listenable: Listenable.merge([controller.page, controller.repaint]),
      builder: (context, _) {
        final strip = (controller.layout?.paged ?? false) && controller.atFit;
        final page = shownPage(controller);
        return Material(
          color: strip
              ? scheme.surface.withValues(alpha: 0.6)
              : scheme.surfaceContainerHigh,
          elevation: strip ? 0 : 3,
          borderRadius: BorderRadius.circular(strip ? 4 : 16),
          child: InkWell(
            borderRadius: BorderRadius.circular(strip ? 4 : 16),
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    pageIndicatorText(l10n, controller, page),
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (shownPages(controller).any(bookmarkedPages.contains)) ...[
                    const SizedBox(width: 4),
                    Icon(
                      TablerIconsFilled.bookmark,
                      size: 14,
                      color: scheme.primary,
                      semanticLabel: l10n.bookmarkMarked,
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A grip on the bottom edge of the page area, or the right edge when
/// scrolling vertically (FR-VIEW-009). Its position maps to the page;
/// dragging it turns pages live, with a thin track shown only while
/// dragging. The first page turned by a drag is a jump the history can
/// undo (FR-VIEW-011).
class ReaderScrubber extends StatefulWidget {
  const ReaderScrubber({super.key, required this.controller});

  final ReaderController controller;

  /// The size of the grip across the edge it sits on.
  static const thickness = 40.0;

  /// The grip's length along the edge.
  static const length = 56.0;

  @override
  State<ReaderScrubber> createState() => _ReaderScrubberState();
}

class _ReaderScrubberState extends State<ReaderScrubber> {
  static const _margin = 8.0;
  bool _dragging = false;
  bool _recorded = false;

  ReaderController get _controller => widget.controller;
  bool get _vertical => _controller.layout is ContinuousLayout;

  /// The page at [global], along the edge the grip moves on.
  int _pageAt(Offset global) {
    final box = context.findRenderObject()! as RenderBox;
    final local = box.globalToLocal(global);
    final extent = _vertical ? box.size.height : box.size.width;
    final travel = extent - 2 * _margin - ReaderScrubber.length;
    final along =
        (_vertical ? local.dy : local.dx) - _margin - ReaderScrubber.length / 2;
    final t = travel <= 0 ? 0.0 : (along / travel).clamp(0.0, 1.0);
    return (t * (_controller.info.pageCount - 1)).round();
  }

  void _drag(Offset global) {
    final page = _pageAt(global);
    if (page == _controller.page.value) return;
    _controller.goToPage(page, record: !_recorded);
    _recorded = true;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    return _ViewBuilder(
      listenable: Listenable.merge([_controller.page, _controller.repaint]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final vertical = _vertical;
          final extent = vertical ? box.maxHeight : box.maxWidth;
          final last = _controller.info.pageCount - 1;
          final t = last <= 0 ? 0.0 : _controller.page.value / last;
          final travel = extent - 2 * _margin - ReaderScrubber.length;
          final at = _margin + t * (travel < 0 ? 0 : travel);
          const across = ReaderScrubber.thickness;
          const along = ReaderScrubber.length;
          final grip = Semantics(
            slider: true,
            label: l10n.pageScrubber,
            value: pageIndicatorText(l10n, _controller, _controller.page.value),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (details) => setState(() {
                _dragging = true;
                _recorded = false;
              }),
              onPanUpdate: (details) => _drag(details.globalPosition),
              onPanEnd: (_) => setState(() => _dragging = false),
              onPanCancel: () => setState(() => _dragging = false),
              child: Center(
                child: Container(
                  width: vertical ? 6 : 36,
                  height: vertical ? 36 : 6,
                  decoration: BoxDecoration(
                    color: _dragging ? scheme.primary : scheme.outline,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            ),
          );
          return Stack(
            children: [
              if (_dragging)
                vertical
                    ? Positioned(
                        top: _margin,
                        bottom: _margin,
                        right: across / 2 - 1,
                        width: 2,
                        child: ColoredBox(color: scheme.outlineVariant),
                      )
                    : Positioned(
                        left: _margin,
                        right: _margin,
                        bottom: across / 2 - 1,
                        height: 2,
                        child: ColoredBox(color: scheme.outlineVariant),
                      ),
              // Keyed, so the track appearing keeps the dragged grip.
              if (vertical)
                Positioned(
                  key: const ValueKey('grip'),
                  right: 0,
                  top: at,
                  width: across,
                  height: along,
                  child: grip,
                )
              else
                Positioned(
                  key: const ValueKey('grip'),
                  left: at,
                  bottom: 0,
                  width: along,
                  height: across,
                  child: grip,
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Back and forward through jumps (FR-VIEW-011), shown after a jump. It
/// fades to a faint state when idle and comes back when used or when the
/// history changes.
class ReaderHistoryControl extends StatefulWidget {
  const ReaderHistoryControl({super.key, required this.controller});

  final ReaderController controller;

  /// How long the control stays fully visible after a change.
  static const idleAfter = Duration(seconds: 3);

  @override
  State<ReaderHistoryControl> createState() => _ReaderHistoryControlState();
}

class _ReaderHistoryControlState extends State<ReaderHistoryControl> {
  Timer? _idle;
  bool _faint = false;

  @override
  void initState() {
    super.initState();
    widget.controller.history.addListener(_wake);
    _wake();
  }

  @override
  void dispose() {
    widget.controller.history.removeListener(_wake);
    _idle?.cancel();
    super.dispose();
  }

  void _wake() {
    _idle?.cancel();
    _idle = Timer(ReaderHistoryControl.idleAfter, () {
      if (mounted) setState(() => _faint = true);
    });
    if (mounted) setState(() => _faint = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final controller = widget.controller;
    if (!controller.canGoBack && !controller.canGoForward) {
      return const SizedBox.shrink();
    }
    return AnimatedOpacity(
      opacity: _faint ? 0.4 : 1,
      duration: const Duration(milliseconds: 300),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        elevation: 3,
        shape: const StadiumBorder(),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(TablerIcons.arrowLeft),
              tooltip: l10n.historyBack,
              onPressed: controller.canGoBack ? controller.goBack : null,
            ),
            IconButton(
              icon: const Icon(TablerIcons.arrowRight),
              tooltip: l10n.historyForward,
              onPressed: controller.canGoForward ? controller.goForward : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// A [ListenableBuilder] for the reader's notifiers, which can fire while
/// the page lays out (a resize relayouts the document): a change during a
/// build or layout rebuilds after that frame instead of during it.
class _ViewBuilder extends StatefulWidget {
  const _ViewBuilder({required this.listenable, required this.builder});

  final Listenable listenable;
  final TransitionBuilder builder;

  @override
  State<_ViewBuilder> createState() => _ViewBuilderState();
}

class _ViewBuilderState extends State<_ViewBuilder> {
  var _scheduled = false;

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_changed);
  }

  @override
  void didUpdateWidget(_ViewBuilder old) {
    super.didUpdateWidget(old);
    if (old.listenable != widget.listenable) {
      old.listenable.removeListener(_changed);
      widget.listenable.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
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
  Widget build(BuildContext context) => widget.builder(context, null);
}

/// Favourites and view options share a menu when the title needs the space.
class ReaderDocumentActions extends StatefulWidget {
  const ReaderDocumentActions({
    super.key,
    required this.library,
    required this.libraryId,
    required this.compact,
    required this.onViewOptions,
    this.onSettings,
  });

  final LibraryRepository? library;
  final int? libraryId;
  final bool compact;
  final VoidCallback onViewOptions;

  /// Opens the app's settings from the reader; no button without it.
  final VoidCallback? onSettings;

  @override
  State<ReaderDocumentActions> createState() => _ReaderDocumentActionsState();
}

enum _ReaderAction { favorite, viewOptions, settings }

class _ReaderDocumentActionsState extends State<ReaderDocumentActions> {
  late Stream<bool?>? _favorite = _watchFavorite();

  Stream<bool?>? _watchFavorite() {
    final id = widget.libraryId;
    return id == null ? null : widget.library?.watchFavorite(id);
  }

  @override
  void didUpdateWidget(ReaderDocumentActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.library != oldWidget.library ||
        widget.libraryId != oldWidget.libraryId) {
      _favorite = _watchFavorite();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final viewOptions = IconButton(
      icon: const Icon(TablerIcons.fileSettings),
      tooltip: l10n.viewOptions,
      onPressed: widget.onViewOptions,
    );
    final onSettings = widget.onSettings;
    final settings = onSettings == null
        ? null
        : IconButton(
            icon: const Icon(TablerIcons.settings),
            tooltip: l10n.settingsTitle,
            onPressed: onSettings,
          );
    final stream = _favorite;
    if (stream == null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [viewOptions, ?settings],
      );
    }
    final library = widget.library!;
    final id = widget.libraryId!;
    return StreamBuilder<bool?>(
      key: ObjectKey(stream),
      stream: stream,
      builder: (context, snapshot) {
        final favorite = snapshot.data;
        if (favorite == null) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [viewOptions, ?settings],
          );
        }
        void toggleFavorite() => unawaited(library.setFavorite(id, !favorite));
        if (!widget.compact) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FavoriteButton(favorite: favorite, onPressed: toggleFavorite),
              viewOptions,
              ?settings,
            ],
          );
        }
        return PopupMenuButton<_ReaderAction>(
          tooltip: l10n.readerDocumentActions,
          onSelected: (action) => switch (action) {
            _ReaderAction.favorite => toggleFavorite(),
            _ReaderAction.viewOptions => widget.onViewOptions(),
            _ReaderAction.settings => onSettings?.call(),
          },
          itemBuilder: (_) => [
            PopupMenuItem(
              value: _ReaderAction.favorite,
              child: Semantics(
                selected: favorite,
                child: Row(
                  children: [
                    FavoriteStar(filled: favorite),
                    const SizedBox(width: 12),
                    Flexible(child: Text(favoriteLabel(l10n, favorite))),
                  ],
                ),
              ),
            ),
            PopupMenuItem(
              value: _ReaderAction.viewOptions,
              child: Row(
                children: [
                  const Icon(TablerIcons.fileSettings),
                  const SizedBox(width: 12),
                  Flexible(child: Text(l10n.viewOptions)),
                ],
              ),
            ),
            if (onSettings != null)
              PopupMenuItem(
                value: _ReaderAction.settings,
                child: Row(
                  children: [
                    const Icon(TablerIcons.settings),
                    const SizedBox(width: 12),
                    Flexible(child: Text(l10n.settingsTitle)),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Why the PDF itself is not saved, and what keeps the changes
/// (FR-FILE-010).
String saveRefusalText(AppLocalizations l10n, SaveRefusal refusal) =>
    switch (refusal) {
      SaveRefusal.readOnly => l10n.annotationReadOnly,
      SaveRefusal.signed => l10n.annotationSigned,
    };

/// What the reader's ⋮ menu does with the document's annotations (#279).
enum ReaderSaveAction {
  save,
  saveCopy,
  autosave,
  recogniseText,
  removeRecognisedText,
  exportAnnotations,
  print,
}

/// The reader's save controls (FR-SAVE-001, FR-SAVE-005, #279): a Save
/// button while changes wait for a save by hand, and the ⋮ menu with
/// Save, Save a copy, this document's autosave switch, Recognise text and
/// Remove recognised text (FR-UTIL-001), Export annotations (FR-ANNO-005) and
/// Print (FR-SAVE-007).
class ReaderSaveActions extends StatelessWidget {
  const ReaderSaveActions({
    super.key,
    required this.changes,
    required this.autosave,
    required this.hasUnsavedChanges,
    required this.canSaveCopy,
    required this.onAction,
    this.canExport = false,
    this.canPrint = false,
    this.canRecognise = false,
    this.recognising,
    this.hasRecognisedText,
  });

  /// Notifies when [autosave] or [hasUnsavedChanges] may have changed.
  final Listenable changes;
  final bool Function() autosave;
  final bool Function() hasUnsavedChanges;
  final bool canSaveCopy;
  final bool canExport;
  final bool canPrint;
  final bool canRecognise;

  /// Whether this document's text is being recognised now.
  final bool Function()? recognising;
  final bool Function()? hasRecognisedText;
  final void Function(ReaderSaveAction action) onAction;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: changes,
      builder: (context, _) {
        final on = autosave();
        final unsaved = hasUnsavedChanges();
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!on && unsaved)
              IconButton(
                key: const ValueKey('reader-save'),
                icon: const Icon(TablerIcons.deviceFloppy),
                tooltip: l10n.annotationSave,
                onPressed: () => onAction(ReaderSaveAction.save),
              ),
            PopupMenuButton<ReaderSaveAction>(
              key: const ValueKey('reader-more'),
              icon: const Icon(TablerIcons.dotsVertical),
              tooltip: l10n.readerMoreOptions,
              onSelected: onAction,
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: ReaderSaveAction.save,
                  enabled: unsaved,
                  child: Text(l10n.annotationSave),
                ),
                if (canSaveCopy)
                  PopupMenuItem(
                    value: ReaderSaveAction.saveCopy,
                    child: Text('${l10n.originalSaveCopy}…'),
                  ),
                CheckedPopupMenuItem(
                  value: ReaderSaveAction.autosave,
                  checked: on,
                  child: Text(l10n.annotationAutosave),
                ),
                if (canRecognise || (hasRecognisedText?.call() ?? false)) ...[
                  const PopupMenuDivider(),
                  if (canRecognise)
                    PopupMenuItem(
                      value: ReaderSaveAction.recogniseText,
                      enabled: !(recognising?.call() ?? false),
                      child: Text('${l10n.ocrRecognise}…'),
                    ),
                  if (hasRecognisedText?.call() ?? false)
                    PopupMenuItem(
                      value: ReaderSaveAction.removeRecognisedText,
                      enabled: !(recognising?.call() ?? false),
                      child: Text('${l10n.ocrRemove}…'),
                    ),
                ],
                if (canExport || canPrint) const PopupMenuDivider(),
                if (canExport)
                  PopupMenuItem(
                    value: ReaderSaveAction.exportAnnotations,
                    child: Text('${l10n.exportAnnotations}…'),
                  ),
                if (canPrint)
                  PopupMenuItem(
                    value: ReaderSaveAction.print,
                    child: Text('${l10n.print}…'),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}
