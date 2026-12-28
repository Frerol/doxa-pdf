// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../annotate/text_box_fonts.dart';
import 'annotation_layer.dart';
import 'annotation_session.dart';
import 'reader_geometry.dart';
import 'shape_painter.dart';
import 'tile_cache.dart';

/// Turns rendered pixels into an image; injectable for tests.
typedef BitmapDecoder = Future<ui.Image> Function(RenderedBitmap bitmap);

Future<ui.Image> decodeBitmap(RenderedBitmap bitmap) {
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    bitmap.pixels,
    bitmap.width,
    bitmap.height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

/// A zoom and offset of the view, for page-turn animations.
typedef ViewState = ({double zoom, Offset offset, bool atFit});

typedef _Anchor = ({int page, double x, double y});

/// Where the reader is, kept across app restarts (FR-VIEW-006): a page,
/// a point of it as fractions of the page size (the top-left corner at a
/// user zoom in continuous mode, the middle otherwise), and the zoom.
/// A saved zoom of zero means to use the current fit setting.
typedef ReadingPosition = ({int page, double x, double y, double zoom});

/// Layers of rectangles drawn over the pages.
enum HighlightLayer {
  searchHits,
  currentHit,
  selection,

  /// The text a markup tool is being dragged over (FR-MARK-004).
  draft,
}

/// A history entry that survives relayouts: a reading point and a zoom.
typedef _Mark = ({_Anchor anchor, double zoom});

/// State of the reader (issues #47, #48): layout, viewport, the image cache
/// and the render requests sent to the engine.
///
/// The view is `screen = (document - offset) * zoom`, in document units
/// (see [PageLayout]). At zoom 1 pages fit the screen as their layout
/// defines (the width in continuous mode, the whole spread when paged).
/// Pan and zoom only change numbers and bump [repaint]; nothing is rebuilt
/// (ADR-0006).
final class ReaderController {
  ReaderController({
    required this.engine,
    required this.document,
    required DocumentInfo info,
    BitmapDecoder decoder = decodeBitmap,
    InkRasterizer inkRasterizer = rasterizeInk,
    int cacheBudgetBytes = 160 << 20,
    ReaderOptions options = const ReaderOptions(),
    ReadingPosition? initialPosition,
    FitMode fitMode = FitMode.page,
    bool zoomOutPastFit = false,
    TextBoxFonts? textBoxFonts,
  }) : _info = info, // ignore: prefer_initializing_formals
       _decode = decoder,
       _rasterizeInk = inkRasterizer,
       _options = options, // ignore: prefer_initializing_formals
       _initial = initialPosition,
       _fitMode = fitMode, // ignore: prefer_initializing_formals
       _zoomOutPastFit = zoomOutPastFit, // ignore: prefer_initializing_formals
       _textBoxFonts = textBoxFonts, // ignore: prefer_initializing_formals
       cache = TileCache(budgetBytes: cacheBudgetBytes) {
    _textBoxFonts?.addListener(_fontsChanged);
  }

  static const minZoom = 0.25;
  static const maxZoom = 8.0;

  /// Zoom used by the smart double tap (FR-VIEW-004).
  static const smartZoomLevel = 2.5;

  final PdfEngine engine;
  final DocumentHandle document;
  DocumentInfo _info;

  /// The pages as they are now: [changePages] replaces it.
  DocumentInfo get info => _info;
  final TileCache cache;
  final BitmapDecoder _decode;

  /// Bumped whenever the picture changes.
  final repaint = ValueNotifier<int>(0);

  TextBoxFonts? _textBoxFonts;

  /// The fonts that text boxes are laid out and painted with; the page
  /// repaints whenever they become ready.
  TextBoxFonts? get textBoxFonts => _textBoxFonts;
  set textBoxFonts(TextBoxFonts? value) {
    if (identical(value, _textBoxFonts)) return;
    _textBoxFonts?.removeListener(_fontsChanged);
    _textBoxFonts = value;
    if (!_disposed) {
      _textBoxFonts?.addListener(_fontsChanged);
      repaint.value++;
    }
  }

  void _fontsChanged() {
    if (!_disposed) repaint.value++;
  }

  /// Coordinates durable edits for a library document.
  AnnotationSession? annotationSession;

  /// The document's annotations; the reader draws Doxa's own (ADR-0005).
  late final annotations = DocumentAnnotations(engine, document)
    ..onChanged = _annotationsChanged;

  /// The stroke being drawn, on its own layer (ADR-0006); null when none.
  final liveStroke = ValueNotifier<LiveStroke?>(null);

  /// The eraser's circle while it erases, drawn with the live stroke.
  final eraserCursor = ValueNotifier<EraserCursor?>(null);

  /// The eraser's preview, drawn with the live stroke; the annotations it
  /// shows are hidden from the page meanwhile ([hideAnnotations]).
  final eraserPreview = ValueNotifier<EraserPreview?>(null);

  /// The shape being drawn (FR-NOTE-004), on the live stroke's layer.
  final liveShape = ValueNotifier<Annotation?>(null);

  /// The ends of the polyline being drawn (FR-NOTE-013), marked on screen:
  /// a tap on [last] finishes it, one on [first] closes it.
  final liveCorners =
      ValueNotifier<({int page, PdfPoint first, PdfPoint last})?>(null);

  /// The lasso's path, selection box and moving annotations (FR-INK-008),
  /// drawn with the live stroke.
  final lassoOverlay = ValueNotifier<LassoOverlay?>(null);

  final _hidden = <int, Set<String>>{};

  AnnotationTint _tint = const AnnotationTint.light();

  /// How Doxa's annotations are coloured for the page's colour mode
  /// (#169). A change makes the ink tiles again, once.
  AnnotationTint get annotationTint => _tint;
  set annotationTint(AnnotationTint value) {
    if (value == _tint) return;
    _tint = value;
    // Every ink image was made with the old colours.
    for (final page in {..._inkVersions.keys, ..._inkBounds.keys}) {
      _inkVersions[page] = _inkVersion(page) + 1;
    }
    _inkTried.clear();
    cache.removeWhere(_isInkKey);
    _ensureInk();
    repaint.value++;
  }

  /// Doxa's annotations of [page] the page draws: the shown ones, less
  /// those an input draws on its own layer for now. Nothing while every
  /// annotation is hidden ([allAnnotationsHidden]).
  Iterable<Annotation> drawnAnnotations(int page) {
    if (allAnnotationsHidden.value) return const [];
    final hidden = _hidden[page];
    final drawn = annotations.drawn(page);
    return hidden == null ? drawn : drawn.where((a) => !hidden.contains(a.id));
  }

  /// Leaves [ids] out of what [page] draws, until called again with
  /// another set (empty to show them all). Ink tiles of the page are made
  /// again once per change, not per frame.
  void hideAnnotations(int page, Set<String> ids) {
    final current = _hidden[page] ?? const <String>{};
    if (setEquals(current, ids)) return;
    if (ids.isEmpty) {
      _hidden.remove(page);
    } else {
      _hidden[page] = Set.of(ids);
    }
    _annotationsChanged({page});
  }

  /// The page under the middle of the screen, for page indicators.
  final page = ValueNotifier<int>(0);

  /// Bumped when [canGoBack] or [canGoForward] change.
  final history = ValueNotifier<int>(0);
  final _back = <_Mark>[];
  final _forward = <_Mark>[];

  final _details = <int, Future<PageDetails>>{};
  final _resolvedDetails = <int, PageDetails>{};
  final _layers = <HighlightLayer, Map<int, List<PdfRect>>>{};
  final _links = <int, Future<List<PageLink>>>{};

  ReaderOptions _options;

  /// Shown by the first layout, then dropped.
  ReadingPosition? _initial;
  PageLayout? _layout;
  Size _viewSize = Size.zero;
  double _devicePixelRatio = 1;
  double _zoom = 1;
  FitMode _fitMode;
  bool _zoomOutPastFit;
  bool _atFit = true;
  double _ox = 0;
  double _oy = 0;
  int _generation = 0;
  int _firstRenderGeneration = 0;
  bool _renderingSuspended = false;

  /// Bumped on every new layout: renders requested for an older layout
  /// have the wrong geometry and are dropped.
  int _layoutEpoch = 0;

  /// Newest request per key: its generation, and whether a new generation
  /// keeps it (see [RenderPriority.keptWhenStale]).
  final _pending = <String, ({int generation, bool kept})>{};
  var _disposed = false;

  ReaderOptions get options => _options;
  PageLayout? get layout => _layout;
  Size get viewSize => _viewSize;
  double get devicePixelRatio => _devicePixelRatio;
  double get zoom => _zoom;

  /// Whether the view follows the fit mode when the viewport changes.
  bool get atFit => _atFit;

  Offset get offset => Offset(_ox, _oy);
  int get pendingRequests => _pending.length;

  /// The visible part of the document, in document units.
  Rect get visibleRect => Rect.fromLTWH(
    _ox,
    _oy,
    _viewSize.width / _zoom,
    _viewSize.height / _zoom,
  );

  /// The page under the middle of the screen.
  int get currentPage => _layout?.pageAt(visibleRect.center) ?? 0;

  /// The spread under the middle of the screen.
  int get currentSpread => _layout?.spreadOf(currentPage) ?? 0;

  double get bucket => zoomBucket(_zoom);

  Offset toDocument(Offset screen) =>
      Offset(_ox + screen.dx / _zoom, _oy + screen.dy / _zoom);

  bool _keepScale = false;

  /// Makes the next [resize] keep a user zoom's page size on screen instead
  /// of its zoom relative to fit. The side panel calls it as it docks or
  /// undocks (UX §7); a rotation keeps the relative zoom.
  void keepScaleOnNextResize() => _keepScale = true;

  /// Lays the document out for a new view size, keeping the reading
  /// position.
  void resize(Size size, double devicePixelRatio) {
    if (size.width <= 0 || size.height <= 0) return;
    if (size == _viewSize && devicePixelRatio == _devicePixelRatio) return;
    final old = _layout;
    final relayout =
        old == null ||
        size.width != _viewSize.width ||
        devicePixelRatio != _devicePixelRatio ||
        (old.usesViewHeight && size.height != _viewSize.height);
    final anchor = _anchor();
    _viewSize = size;
    _devicePixelRatio = devicePixelRatio;
    if (relayout) _relayout();
    // After [keepScaleOnNextResize], a user zoom keeps the page's size on
    // screen: the layout scales with the view width, so the zoom makes up
    // for it, and a narrower view clips the page instead of shrinking it.
    final keepScale = _keepScale;
    _keepScale = false;
    final layout = _layout;
    if (keepScale &&
        !_atFit &&
        old != null &&
        anchor != null &&
        layout != null) {
      final before = old.pageRect(anchor.page).width;
      final after = layout.pageRect(anchor.page).width;
      if (before > 0 && after > 0) {
        _zoom = (_zoom * before / after).clamp(minZoom, maxZoom);
      }
    }
    _restore(old == null ? _takeInitial() : anchor);
    // The whole page of the old size may be too small for the new one.
    if (!_zoomOutPastFit && !_atFit && old != null && _zoom < lowestZoom) {
      _zoom = lowestZoom;
      _restore(anchor);
    }
    _changed();
  }

  /// Switches layout or page-turning options (FR-VIEW-002, FR-VIEW-003,
  /// FR-VIEW-017..019), keeping the current page.
  void setOptions(ReaderOptions options) {
    if (options == _options) return;
    final layoutChanged =
        options.mode != _options.mode ||
        options.rightToLeft != _options.rightToLeft ||
        options.coverPage != _options.coverPage;
    _options = options;
    if (!layoutChanged || _layout == null) return;
    final current = currentPage;
    _relayout();
    _atFit = true;
    _showPage(current);
    _changed();
  }

  void _relayout() {
    _layout = buildLayout(info, _options, _viewSize);
    // Tiles depend on the page size in pixels: drop those of the old layout.
    _layoutEpoch++;
    _pending.removeWhere((key, _) => key.startsWith('t:'));
    cache.removeWhere((key) => key.startsWith('t:') || _isInkKey(key));
  }

  /// The reading position: a page and a point of it, as fractions of the
  /// page size. A continuous view at a user zoom uses its top-left corner;
  /// other views use the middle of the screen.
  _Anchor? _anchor() {
    final layout = _layout;
    if (layout == null || layout.pageCount == 0) return null;
    final visible = visibleRect;
    final point = layout is ContinuousLayout && !_atFit
        ? visible.topLeft
        : visible.center;
    final page = layout.pageAt(point);
    final rect = layout.pageRect(page);
    return (
      page: page,
      x: (point.dx - rect.left) / rect.width,
      y: (point.dy - rect.top) / rect.height,
    );
  }

  void _restore(_Anchor? anchor) {
    final layout = _layout!;
    if (layout.pageCount == 0) return;
    if (anchor == null) {
      // First layout: start at the first page, which is the rightmost cell
      // when reading right to left.
      _showPage(0);
      return;
    }
    if (_atFit) {
      _showPage(anchor.page);
      if (layout is ContinuousLayout && _fitMode == FitMode.width) {
        final rect = layout.pageRect(anchor.page);
        _oy = rect.top + anchor.y * rect.height - visibleRect.height / 2;
      }
      return;
    }
    final rect = layout.pageRect(anchor.page);
    final point = Offset(
      rect.left + anchor.x * rect.width,
      rect.top + anchor.y * rect.height,
    );
    if (layout is ContinuousLayout) {
      _ox = point.dx;
      _oy = point.dy;
    } else {
      // Keep the zoom and put the same point back in the middle.
      _ox = point.dx - _viewSize.width / _zoom / 2;
      _oy = point.dy - _viewSize.height / _zoom / 2;
    }
  }

  /// Moves the view by a screen-space [delta] (a finger drag).
  void panBy(Offset delta) {
    _ox -= delta.dx / _zoom;
    _oy -= delta.dy / _zoom;
    _changed();
  }

  /// The smallest zoom a pinch reaches: the one that shows the whole page or
  /// spread on screen, whatever the chosen fit (#425), or [minZoom] when
  /// zooming out past it is allowed (#120). Below it, a single page would
  /// show its neighbours.
  double get lowestZoom {
    final layout = _layout;
    if (_zoomOutPastFit ||
        layout == null ||
        layout.pageCount == 0 ||
        _viewSize.isEmpty) {
      return minZoom;
    }
    final spread = currentSpread;
    return math
        .min(_fitView(spread).zoom, _pageZoom(layout.spreadRect(spread)))
        .clamp(minZoom, maxZoom);
  }

  bool _pinching = false;

  /// Whether fingers are zooming now. Meanwhile no page or ink tile is
  /// asked for or rasterises: the zoom level keeps changing, so the tiles
  /// of a level would arrive when the pinch has left it, and handling them
  /// stalled the UI thread for up to 110 ms per gap on the tablet (#201).
  /// Cached tiles of other levels and the previews stand in until the
  /// fingers lift; then the new level is asked for. Previews still are:
  /// they do not depend on the zoom, and a page a pinch brings on screen
  /// without one would be blank, or draw its ink as vectors every frame
  /// (#175).
  bool get pinching => _pinching;
  set pinching(bool value) {
    if (_pinching == value) return;
    _pinching = value;
    if (!value) {
      _ensure();
      _ensureInk();
      repaint.value++;
    }
  }

  /// The zoom at which the whole [cell] of a page or spread is on screen.
  double _pageZoom(Rect cell) =>
      math.min(_viewSize.width / cell.width, _viewSize.height / cell.height);

  /// Sets the zoom so that [documentPoint] stays under [screenPoint]. At
  /// [lowestZoom] the view goes back to the fit of the current page, or
  /// shows the whole page when the fit is larger than that.
  void zoomAround(double zoom, Offset documentPoint, Offset screenPoint) {
    final lowest = lowestZoom;
    final layout = _layout;
    if (!_zoomOutPastFit &&
        layout != null &&
        layout.pageCount > 0 &&
        zoom < lowest * (1 - 1e-9)) {
      final spread = currentSpread;
      final fit = _fitView(spread);
      final fitIsLowest = fit.zoom <= lowest * (1 + 1e-9);
      if (layout is! ContinuousLayout) {
        if (fitIsLowest) {
          _fitCurrentPage();
          return;
        }
        _atFit = false;
        _zoom = lowest;
        final view = _userViewInCell(layout.spreadRect(spread), offset);
        _ox = view.offset.dx;
        _oy = view.offset.dy;
        _changed();
        return;
      }
      // A continuous view keeps its scroll position under the fingers.
      if (!fitIsLowest) {
        zoomAround(lowest, documentPoint, screenPoint);
        return;
      }
      _atFit = true;
      _zoom = fit.zoom;
      _ox = fit.offset.dx;
      _oy = documentPoint.dy - screenPoint.dy / _zoom;
      _changed();
      return;
    }
    _atFit = false;
    _zoom = zoom.clamp(lowest, maxZoom);
    _ox = documentPoint.dx - screenPoint.dx / _zoom;
    _oy = documentPoint.dy - screenPoint.dy / _zoom;
    _changed();
  }

  /// Sets a user zoom around the middle of the screen.
  void zoomTo(double zoom) {
    final centre = _viewSize.center(Offset.zero);
    zoomAround(zoom, toDocument(centre), centre);
  }

  /// Changes the fit preference, immediately re-fitting a view at fit.
  void setFitMode(FitMode mode) {
    if (_fitMode == mode) return;
    _fitMode = mode;
    if (_atFit) _fitCurrentPage();
  }

  /// Allows or stops zooming out past the fit (#120). A view below the fit
  /// goes back to it when the limit returns.
  void setZoomOutPastFit(bool allowed) {
    if (_zoomOutPastFit == allowed) return;
    _zoomOutPastFit = allowed;
    if (!allowed && !_atFit && _zoom < lowestZoom) _fitCurrentPage();
  }

  /// Fits the current page or spread to the viewport width.
  void fitWidth() {
    _fitMode = FitMode.width;
    _fitCurrentPage();
  }

  /// Fits the whole current page or spread in the viewport.
  void fitPage() {
    _fitMode = FitMode.page;
    _fitCurrentPage();
  }

  void _fitCurrentPage() {
    final layout = _layout;
    if (layout == null || layout.pageCount == 0) return;
    _atFit = true;
    _showPage(currentPage);
    _changed();
  }

  ViewState _fitView(int spread) {
    final layout = _layout!;
    final cell = layout.spreadRect(spread);
    var bounds = cell;
    if (_fitMode == FitMode.width) {
      bounds = layout
          .pagesOf(spread)
          .map(layout.pageRect)
          .reduce((first, second) => first.expandToInclude(second));
    }
    final widthZoom = _viewSize.width / bounds.width;
    final zoom = _fitMode == FitMode.width ? widthZoom : _pageZoom(bounds);
    final centered = bounds.center - _viewSize.center(Offset.zero) / zoom;
    return (
      zoom: zoom,
      offset:
          _fitMode == FitMode.width && bounds.height * zoom > _viewSize.height
          ? Offset(centered.dx, bounds.top)
          : centered,
      atFit: true,
    );
  }

  /// Double tap (FR-VIEW-004): zoom in relative to fit at the tapped point,
  /// or return to the chosen fit mode.
  void smartZoom(Offset screenPoint) {
    final layout = _layout;
    if (layout == null || layout.pageCount == 0) return;
    final point = toDocument(screenPoint);
    if (_atFit) {
      zoomAround(_zoom * smartZoomLevel, point, screenPoint);
    } else {
      _atFit = true;
      _showPage(layout.pageAt(point));
      _changed();
    }
  }

  /// Shows [page]: at the top of the screen in continuous mode, or its
  /// spread when paged.
  ///
  /// With [record], the jump can be undone with [goBack] (FR-VIEW-011).
  void goToPage(int page, {bool record = false}) {
    final layout = _layout;
    if (layout == null || page < 0 || page >= layout.pageCount) return;
    if (record && page != currentPage) _record();
    _showPage(page);
    _changed();
  }

  /// The label of [page] (FR-VIEW-014), or its 1-based number when the
  /// document has none.
  String pageLabel(int page) => info.pageLabels[page] ?? '${page + 1}';

  /// The page a user typed in "Go to page" (FR-VIEW-009): a page label
  /// such as `iv` or `A-1` first, then a 1-based page number. Null when
  /// nothing matches.
  int? parsePageInput(String input) {
    final text = input.trim();
    if (text.isEmpty) return null;
    final lower = text.toLowerCase();
    for (var i = 0; i < info.pageCount; i++) {
      if (info.pageLabels[i]?.toLowerCase() == lower) return i;
    }
    final number = int.tryParse(text);
    if (number == null || number < 1 || number > info.pageCount) return null;
    return number - 1;
  }

  /// Crop box and rotation of [page], loaded once.
  Future<PageDetails> pageDetails(int page) => _details[page] ??= () async {
    final epoch = _pagesEpoch;
    final details = await engine.pageDetails(document, page);
    if (epoch == _pagesEpoch) _resolvedDetails[page] = details;
    return details;
  }();

  /// Counts page changes: details asked for before one are for old indexes.
  int _pagesEpoch = 0;

  /// Notifies when pages were inserted or removed.
  Listenable get pagesChanged => _pagesChanged;
  final _pagesChanged = ValueNotifier<int>(0);

  /// Maps an old page to its new position during [pagesChanged] notifications.
  int Function(int page)? get pageChangeDestination => _pageChangeDestination;
  int Function(int page)? _pageChangeDestination;

  /// Shows the document with other pages (FR-NOTE-005): [info] describes
  /// them, and [shift] gives where each old page is now, or null if it is
  /// gone. The reading position and the jump history follow their pages;
  /// whatever else was kept by page is asked for again.
  void changePages(
    DocumentInfo info,
    int? Function(int page) shift, {
    bool removedOriginalPages = false,
  }) {
    if (_disposed) return;
    final here = _anchor();
    final oldCount = _info.pageCount;
    int destination(int page) {
      if (!removedOriginalPages) return nearestPage(page, shift);
      for (var next = page; next < oldCount; next++) {
        if (shift(next) case final kept?) return kept;
      }
      return info.pageCount - 1;
    }

    _Anchor moved(_Anchor anchor) =>
        (page: destination(anchor.page), x: anchor.x, y: anchor.y);

    _info = info;
    _pagesEpoch++;
    _details.clear();
    _resolvedDetails.clear();
    _links.clear();
    _layers.clear();
    _hidden.clear();
    _inkBounds.clear();
    _inkVersions.clear();
    _inkTried.clear();
    for (final marks in [_back, _forward]) {
      final kept = [
        for (final mark in marks)
          if (shift(mark.anchor.page) != null)
            (anchor: moved(mark.anchor), zoom: mark.zoom),
      ];
      marks
        ..clear()
        ..addAll(kept);
    }
    if (_initial case final initial?) {
      final anchor = moved((page: initial.page, x: initial.x, y: initial.y));
      _initial = (
        page: anchor.page,
        x: anchor.x,
        y: anchor.y,
        zoom: initial.zoom,
      );
    }
    // Renders under way are of the old pages.
    _firstRenderGeneration = ++_generation;
    engine.setGeneration(document, _generation);
    _pending.clear();
    _loadedAhead.clear();
    cache.clear();
    if (_layout != null) {
      _relayout();
      if (here != null) _restore(moved(here));
      _changed();
    }
    history.value++;
    _pageChangeDestination = destination;
    try {
      _pagesChanged.value++;
    } finally {
      _pageChangeDestination = null;
    }
    annotationsChanged.value++;
    if (_loadingAll != null) {
      _loadingAll = null;
      unawaited(loadAllAnnotations());
    }
  }

  /// [rect] of [page] (PDF user space) in document units, or null until the
  /// page's details have loaded.
  Rect? documentRect(int page, PdfRect rect) {
    final layout = _layout;
    final details = _resolvedDetails[page];
    if (layout == null || details == null || page >= layout.pageCount) {
      return null;
    }
    final pageRect = layout.pageRect(page);
    final transform = _transform(details, pageRect);
    if (transform == null) return null;
    final (x1, y1) = transform.toView(PdfPoint(rect.left, rect.bottom));
    final (x2, y2) = transform.toView(PdfPoint(rect.right, rect.top));
    return Rect.fromPoints(
      Offset(x1, y1),
      Offset(x2, y2),
    ).shift(pageRect.topLeft);
  }

  /// Where [note]'s icon is drawn, in document units: from the note's
  /// top-left corner, upright and the same size on screen at every zoom
  /// (FR-NOTE-001, `/NoZoom` and `/NoRotate`). Null until its page's
  /// details have loaded.
  Rect? noteRect(TextNote note) {
    final at = note.at;
    final corner = documentRect(
      note.pageIndex,
      PdfRect(at.x, at.y, at.x, at.y),
    )?.topLeft;
    return corner == null ? null : corner & Size.square(noteIconSize / zoom);
  }

  /// Where the mark of [markup]'s note is drawn, in document units
  /// (FR-NOTE-002): over the top corner where its text starts, mostly
  /// above and before it, upright and the same size on screen at every
  /// zoom. Null until its page's details have loaded.
  Rect? markupNoteRect(TextMarkup markup) {
    // A quad's first point is the top corner where its text starts.
    final start = markup.quads.first.p1;
    final at = documentRect(
      markup.pageIndex,
      PdfRect(start.x, start.y, start.x, start.y),
    )?.topLeft;
    if (at == null) return null;
    final side = markupNoteIconSize / zoom;
    return Rect.fromCenter(
      center: at - Offset(side * 0.25, side * 0.25),
      width: side,
      height: side,
    );
  }

  /// The matrix from PDF user space of [page] to document units, or null
  /// until the page's details have loaded.
  Float64List? userToDocument(int page) {
    final layout = _layout;
    final details = _resolvedDetails[page];
    if (layout == null || details == null || page >= layout.pageCount) {
      return null;
    }
    final pageRect = layout.pageRect(page);
    final transform = _transform(details, pageRect);
    return transform == null ? null : userToDocumentMatrix(transform, pageRect);
  }

  /// The committed ink of [tool] on [tile] once it is rasterised, or
  /// null. Frames composite these tiles instead of replaying every stroke
  /// (ADR-0006); [_ensureInk] builds them ahead of the screen.
  ui.Image? inkTile(TileSpec tile, InkTool tool) =>
      cache.peek(_inkKey(tile.key, tool));

  /// Doxa's ink of [tool] that touches [tile]. While its tile is not
  /// rasterised, the painter draws these as vectors, so ink never blinks.
  List<InkAnnotation> inksOn(TileSpec tile, InkTool tool) => [
    for (final (ink, rect) in _inkRects(tile.page))
      if (ink.tool == tool && rect.overlaps(tile.destination)) ink,
  ];

  /// Doxa's ink of [page] with its bounds in document units, kept until
  /// the page's annotations or the layout change.
  List<(InkAnnotation, Rect)> _inkRects(int page) {
    final key = (_layoutEpoch, _inkVersion(page));
    final cached = _inkBounds[page];
    if (cached != null && cached.$1 == key) return cached.$2;
    if (userToDocument(page) == null) return const [];
    final list = [
      for (final a in drawnAnnotations(page))
        if (a is InkAnnotation)
          if (documentRect(page, a.rect) case final rect?) (a, rect),
    ];
    _inkBounds[page] = (key, list);
    return list;
  }

  final _inkBounds = <int, ((int, int), List<(InkAnnotation, Rect)>)>{};
  final _inkVersions = <int, int>{};
  final _inkPending = <String>{};

  /// Ink tiles rasterised since the view or the ink last changed. One the
  /// cache drops for the budget is not made again until then, which would
  /// loop.
  final _inkTried = <String>{};
  var _inkWanted = <TileSpec>[];
  final InkRasterizer _rasterizeInk;

  int _inkVersion(int page) => _inkVersions[page] ?? 0;

  /// At most this many ink tiles rasterise at once, so a new zoom level
  /// spreads its work over frames.
  static const maxInkRasterizing = 4;

  /// The width in pixels of a page's ink preview: one bitmap of all its
  /// ink, which stands in while tiles of a new zoom level rasterise, so a
  /// pinch never replays vectors (about 4 MB per page and tool).
  static const inkPreviewPixels = 1024;

  /// Rasterises what [_inkWanted] needs, a few at a time: the ink previews
  /// of its pages first, then its tiles (the screen first, then one screen
  /// ahead).
  void _ensureInk() {
    // Hidden ink is not drawn, so it is not rasterised either.
    if (_disposed || _renderingSuspended || allAnnotationsHidden.value) {
      return;
    }
    final layout = _layout;
    if (layout == null) return;
    for (final page in {for (final tile in _inkWanted) tile.page}) {
      final rect = layout.pageRect(page);
      if (rect.width <= 0) continue;
      final height = math.max(
        1,
        (rect.height / rect.width * inkPreviewPixels).ceil(),
      );
      for (final tool in InkTool.values) {
        final inks = [
          for (final (ink, _) in _inkRects(page))
            if (ink.tool == tool) ink,
        ];
        if (!_rasterize(
          _inkPreviewKey(page, tool),
          page,
          inks,
          rect,
          inkPreviewPixels,
          height,
        )) {
          return;
        }
      }
    }
    if (_pinching) return;
    for (final tile in _inkWanted) {
      for (final tool in InkTool.values) {
        if (!_rasterize(
          _inkKey(tile.key, tool),
          tile.page,
          inksOn(tile, tool),
          tile.destination,
          tile.width,
          tile.height,
        )) {
          return;
        }
      }
    }
  }

  /// Starts rasterising [inks] of [page] that cover [destination] into a
  /// [width] × [height] image cached as [key], unless it is cached, was
  /// tried since the last change, or there is nothing to draw. Returns
  /// false when enough are already rasterising.
  bool _rasterize(
    String key,
    int page,
    List<InkAnnotation> inks,
    Rect destination,
    int width,
    int height,
  ) {
    if (_inkPending.length >= maxInkRasterizing) return false;
    if (_inkTried.contains(key) || cache.contains(key) || inks.isEmpty) {
      return true;
    }
    final matrix = userToDocument(page);
    if (matrix == null) return true;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..scale(width / destination.width)
      ..translate(-destination.left, -destination.top)
      ..transform(matrix);
    for (final ink in inks) {
      paintInk(
        canvas,
        ink,
        _tint,
        within: (toDocument: matrix, area: destination),
      );
    }
    final picture = recorder.endRecording();
    _inkPending.add(key);
    _inkTried.add(key);
    final version = _inkVersion(page), epoch = _layoutEpoch;
    unawaited(
      _rasterizeInk(picture, width, height)
          .then((image) {
            if (_disposed ||
                epoch != _layoutEpoch ||
                version != _inkVersion(page)) {
              image.dispose();
              return;
            }
            cache.put(key, image);
            // Ink images share the page tiles' budget.
            cache.evict(keep: visibleKeys());
            repaint.value++;
          }, onError: (Object _) {})
          .whenComplete(() {
            picture.dispose();
            _inkPending.remove(key);
            _ensureInk();
          }),
    );
    return true;
  }

  /// What stands in for the ink of [tool] on [page] where its tiles at the
  /// current zoom are not rasterised yet: the page's ink preview, then the
  /// cached ink tiles of other zoom levels, the nearest last, each with
  /// where it goes in document units. Empty when there are none, and the
  /// painter then draws vectors.
  List<(ui.Image, Rect)> inkStandIns(int page, InkTool tool) {
    final layout = _layout;
    if (layout == null) return const [];
    final preview = cache.peek(_inkPreviewKey(page, tool));
    return [
      if (preview != null) (preview, layout.pageRect(page)),
      ..._otherLevels(layout, page, 'i${tool.index}:$page:'),
    ];
  }

  /// The cached page tiles of [page] at other zoom levels, the nearest
  /// last, each with where it goes in document units. While a pinch asks
  /// for no tiles, they keep the page sharper than its preview (#201).
  List<(ui.Image, Rect)> tileStandIns(int page) {
    final layout = _layout;
    if (layout == null) return const [];
    return _otherLevels(layout, page, 't:$page:');
  }

  /// The cached tiles whose keys start with [prefix] (`<kind>:<page>:`)
  /// at zoom levels other than the current one, farthest first.
  List<(ui.Image, Rect)> _otherLevels(
    PageLayout layout,
    int page,
    String prefix,
  ) {
    final rect = layout.pageRect(page);
    final tiles = <(double, ui.Image, Rect)>[];
    for (final key in cache.keys) {
      if (!key.startsWith(prefix)) continue;
      // <kind>:<page>:<bucket>:<column>:<row>
      final parts = key.split(':');
      if (parts.length != 5) continue;
      final keyBucket = double.tryParse(parts[2]);
      final column = int.tryParse(parts[3]), row = int.tryParse(parts[4]);
      if (keyBucket == null || column == null || row == null) continue;
      if (keyBucket == bucket) continue;
      final image = cache.peek(key)!;
      final pxPerUnit = keyBucket * _devicePixelRatio;
      final units = tilePixels / pxPerUnit;
      tiles.add((
        (math.log(keyBucket / bucket)).abs(),
        image,
        Rect.fromLTWH(
          rect.left + column * units,
          rect.top + row * units,
          image.width / pxPerUnit,
          image.height / pxPerUnit,
        ),
      ));
    }
    // Farthest first, so the sharpest nearby level ends on top.
    tiles.sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final (_, image, destination) in tiles) (image, destination)];
  }

  static String _inkPreviewKey(int page, InkTool tool) =>
      'i${tool.index}:$page:preview';

  static String _inkKey(String tileKey, InkTool tool) =>
      'i${tool.index}${tileKey.substring(1)}';

  static bool _isInkKey(String key) => key.startsWith('i');

  /// Bumped when annotations load or change, unlike [repaint], which pan
  /// and zoom bump too: for views of the annotations, such as the review
  /// panel (FR-ANNO-003).
  final annotationsChanged = ValueNotifier<int>(0);

  Future<void>? _loadingAll;

  /// Loads the annotations of every page, one page at a time so the pages
  /// on screen come first (FR-ANNO-003). Done once; a damaged page has
  /// none.
  Future<void> loadAllAnnotations() => _loadingAll ??= () async {
    for (var page = 0; page < info.pageCount; page++) {
      if (_disposed) return;
      if (annotations.isLoaded(page)) continue;
      try {
        await pageDetails(page);
      } on PdfEngineException {
        // Its annotations still load, or come back empty.
      }
      if (_disposed) return;
      await annotations.load(page);
    }
  }();

  void _annotationsChanged(Set<int> pages) {
    if (_disposed) return;
    annotationsChanged.value++;
    for (final page in pages) {
      _inkVersions[page] = _inkVersion(page) + 1;
    }
    _inkTried.removeWhere(
      (key) => pages.contains(int.tryParse(key.split(':')[1])),
    );
    // Old tiles would show the old ink: drop them. Until new ones are
    // rasterised, the painter draws the page's ink as vectors.
    cache.removeWhere((key) {
      if (!_isInkKey(key)) return false;
      final page = int.tryParse(key.split(':')[1]);
      return pages.contains(page);
    });
    _ensureInk();
    repaint.value++;
  }

  /// Whether every annotation is hidden for clean reading (FR-ANNO-004):
  /// Doxa's are not drawn and the pages render without other apps'. It
  /// lasts while the document is open and is not saved; the file does not
  /// change. Change it with [setAllAnnotationsHidden].
  final allAnnotationsHidden = ValueNotifier<bool>(false);

  /// Hides or shows every annotation (FR-ANNO-004). The pages render
  /// again once, without or with other apps' annotations; renders under
  /// way for the old state are dropped.
  void setAllAnnotationsHidden(bool hidden) {
    if (_disposed || hidden == allAnnotationsHidden.value) return;
    allAnnotationsHidden.value = hidden;
    bool isPage(String key) => key.startsWith('p:') || key.startsWith('t:');
    _firstRenderGeneration = ++_generation;
    engine.setGeneration(document, _generation);
    _pending.removeWhere((key, _) => isPage(key));
    _loadedAhead.removeWhere(isPage);
    cache.removeWhere(isPage);
    _ensure();
    _ensureInk();
    repaint.value++;
  }

  /// Renders [page] again, after another app's annotation on it changed:
  /// its tiles show the change (ADR-0005).
  void reloadPage(int page) {
    if (_disposed) return;
    bool ofPage(String key) => key == 'p:$page' || key.startsWith('t:$page:');
    _pending.removeWhere((key, _) => ofPage(key));
    cache.removeWhere(ofPage);
    _ensure();
    repaint.value++;
  }

  /// A point in document units mapped to PDF user space of [page], or null
  /// until the page's details have loaded.
  PdfPoint? userPoint(int page, Offset documentPoint) {
    final layout = _layout;
    final details = _resolvedDetails[page];
    if (layout == null || details == null) return null;
    final pageRect = layout.pageRect(page);
    final transform = _transform(details, pageRect);
    return transform?.toUser(
      documentPoint.dx - pageRect.left,
      documentPoint.dy - pageRect.top,
    );
  }

  /// The counterclockwise quarter turns, in PDF user space, of something
  /// that stands upright on [page] as shown; null until its details load.
  int? uprightTurn(int page) {
    final sheet = _layout?.pageRect(page);
    if (sheet == null) return null;
    final a = userPoint(page, sheet.topLeft);
    final b = userPoint(page, sheet.topRight);
    if (a == null || b == null) return null;
    return (math.atan2(b.y - a.y, b.x - a.x) / (math.pi / 2)).round() % 4;
  }

  /// Rectangles of [layer] on [page], in PDF user space.
  List<PdfRect> highlights(HighlightLayer layer, int page) =>
      _layers[layer]?[page] ?? const [];

  /// Replaces [layer] (rectangles per page, PDF user space) and repaints
  /// once the pages' details are known.
  void setHighlights(HighlightLayer layer, Map<int, List<PdfRect>> rects) {
    if (_disposed) return;
    if (rects.isEmpty) {
      if (_layers.remove(layer) != null) repaint.value++;
      return;
    }
    _layers[layer] = rects;
    _loadVisibleDetails();
    repaint.value++;
  }

  /// Loads the details of visible pages that have highlights, so they can
  /// be drawn; pages off screen load when they scroll in.
  void _loadVisibleDetails() {
    final layout = _layout;
    if (layout == null || _layers.isEmpty) return;
    for (final page in layout.pagesIn(visibleRect)) {
      if (_resolvedDetails.containsKey(page)) continue;
      if (!_layers.values.any((rects) => rects.containsKey(page))) continue;
      unawaited(
        pageDetails(page).then((_) {
          if (!_disposed) repaint.value++;
        }, onError: (Object _) {}),
      );
    }
  }

  /// Scrolls so that [rect] of [page] is on screen, keeping the zoom (search
  /// results, FR-TEXT-001). Paged layouts show its spread.
  Future<void> reveal(int page, PdfRect rect) async {
    if (_layout == null || page < 0 || page >= info.pageCount) return;
    try {
      await pageDetails(page);
    } on PdfEngineException {
      // Fall back to showing the page.
    }
    final layout = _layout;
    if (_disposed || layout == null) return;
    final target = documentRect(page, rect);
    if (layout.paged && layout.spreadOf(page) != currentSpread) {
      final view = viewForSpread(layout.spreadOf(page), keepZoom: true);
      _applyView(view);
    }
    if (target == null) {
      if (!layout.paged) _showPage(page);
      _changed();
      return;
    }
    final visible = visibleRect;
    if (!visible.deflate(8 / _zoom).contains(target.center)) {
      if (layout is ContinuousLayout || _zoom > 1.05) {
        _oy = target.center.dy - visible.height / 2;
      }
      if (layout is! ContinuousLayout || _zoom > 1.05) {
        _ox = target.center.dx - visible.width / 2;
      }
    }
    _changed();
  }

  /// The transform from PDF user space of [page] to document units
  /// relative to the page's top-left corner, or null for a degenerate page.
  PageTransform? _transform(PageDetails details, Rect rect) {
    final (viewWidth, _) = details.transform().viewSize;
    final scale = rect.width / viewWidth;
    if (!scale.isFinite || scale <= 0) return null;
    return details.transform(scale: scale);
  }

  /// Maps a destination point in PDF user space to document units. A
  /// missing coordinate means "the start of the page" along its own axis,
  /// which a rotated page turns sideways or upside down.
  Future<Offset> _documentPoint(int page, double? x, double? y) async {
    final details = await pageDetails(page);
    final rect = _layout!.pageRect(page);
    final transform = _transform(details, rect);
    if (transform == null) return rect.topLeft;
    final crop = details.cropBox;
    var (vx, vy) = transform.toView(PdfPoint(x ?? crop.left, y ?? crop.top));
    final sideways = details.rotation == 90 || details.rotation == 270;
    // User x runs along the view's x axis unless the page is turned.
    if (x == null) sideways ? vy = 0 : vx = 0;
    if (y == null) sideways ? vx = 0 : vy = 0;
    return rect.topLeft + Offset(vx, vy);
  }

  /// The link under [screenPoint], if any (FR-VIEW-010).
  Future<LinkTarget?> linkAt(Offset screenPoint) async {
    final layout = _layout;
    if (layout == null || layout.pageCount == 0) return null;
    final point = toDocument(screenPoint);
    final page = layout.pageAt(point);
    final rect = layout.pageRect(page);
    if (!rect.contains(point)) return null;
    try {
      final details = await pageDetails(page);
      final links = await (_links[page] ??= engine.pageLinks(document, page));
      final transform = _transform(details, rect);
      if (transform == null) return null;
      final user = transform.toUser(point.dx - rect.left, point.dy - rect.top);
      for (final link in links) {
        if (link.rect.contains(user)) return link.target;
      }
    } on PdfEngineException {
      // A damaged page has no usable links.
    }
    return null;
  }

  /// Jumps to an outline entry or link target inside the document, so that
  /// [goBack] returns here (FR-VIEW-007, FR-VIEW-010, FR-VIEW-011).
  Future<void> goToDestination(PdfDestination destination) async {
    final page = destination.pageIndex;
    if (_layout == null || page < 0 || page >= info.pageCount) return;
    Offset? point;
    try {
      point = await _documentPoint(page, destination.x, destination.y);
    } on PdfEngineException {
      point = null;
    }
    // The layout may have changed while the page details loaded.
    final layout = _layout;
    if (_disposed || layout == null) return;
    point ??= layout.pageRect(page).topLeft;
    _record();
    if (layout.paged || (destination.x == null && destination.y == null)) {
      _showPage(page);
    } else if (layout is ContinuousLayout) {
      _oy = point.dy;
      if (destination.x != null && _zoom > 1) _ox = point.dx;
    } else {
      _ox = point.dx;
    }
    _changed();
  }

  bool get canGoBack => _back.isNotEmpty;
  bool get canGoForward => _forward.isNotEmpty;

  /// Returns to where the reader was before the last jump.
  void goBack() => _travel(_back, _forward);

  /// Undoes [goBack].
  void goForward() => _travel(_forward, _back);

  void _travel(List<_Mark> from, List<_Mark> to) {
    final here = _mark();
    if (from.isEmpty || here == null) return;
    to.add(here);
    final mark = from.removeLast();
    history.value++;
    _restoreZoom(mark.zoom);
    _restore(mark.anchor);
    _changed();
  }

  /// The current reading position, or null before the first layout.
  ReadingPosition? get position {
    final mark = _mark();
    if (mark == null) return _initial;
    final (:anchor, :zoom) = mark;
    return (page: anchor.page, x: anchor.x, y: anchor.y, zoom: zoom);
  }

  /// The saved position as an anchor, with its zoom applied, or null when
  /// there is none or it no longer fits the document.
  _Anchor? _takeInitial() {
    final initial = _initial;
    _initial = null;
    if (initial == null ||
        initial.page < 0 ||
        initial.page >= info.pageCount ||
        !initial.zoom.isFinite) {
      return null;
    }
    _restoreZoom(initial.zoom);
    return (
      page: initial.page,
      x: initial.x.isFinite ? initial.x.clamp(0, 1) : 0,
      y: initial.y.isFinite ? initial.y.clamp(0, 1) : 0,
    );
  }

  void _restoreZoom(double zoom) {
    _atFit = zoom == fitReadingZoom || zoom < lowestZoom;
    if (!_atFit) _zoom = zoom.clamp(minZoom, maxZoom);
  }

  _Mark? _mark() {
    final anchor = _anchor();
    return anchor == null
        ? null
        : (anchor: anchor, zoom: _atFit ? fitReadingZoom : _zoom);
  }

  /// Remembers the reading position before a jump.
  void _record() {
    final here = _mark();
    if (here == null) return;
    _back.add(here);
    if (_back.length > 100) _back.removeAt(0);
    _forward.clear();
    history.value++;
  }

  /// The preview of [page] for the thumbnails panel (FR-VIEW-008), or null
  /// while it renders.
  ui.Image? thumbnail(int page) {
    final layout = _layout;
    if (layout == null || page < 0 || page >= layout.pageCount) return null;
    final spec = previewFor(layout, page);
    final image = cache.peek(spec.key);
    if (image == null) _request(spec, RenderPriority.thumbnail);
    return image;
  }

  void _showPage(int page) {
    final layout = _layout!;
    if (layout.pageCount == 0) return;
    final spread = layout.spreadOf(page);
    if (_atFit || layout.paged) {
      _applyView(viewForSpread(spread, keepZoom: true));
    } else if (layout is ContinuousLayout) {
      _oy = layout.pageRect(page).top;
    } else {
      _ox = layout.spreadRect(spread).left;
    }
  }

  /// Applies a view computed by [viewForSpread] or [settle]; used by
  /// page-turn animations.
  void setView(ViewState view) {
    _applyView(view);
    _changed();
  }

  void _applyView(ViewState view) {
    _atFit = view.atFit;
    _zoom = view.zoom;
    _ox = view.offset.dx;
    _oy = view.offset.dy;
  }

  /// The view showing [spread] in a paged layout. With [keepZoom], a user
  /// zoom and the position inside the cell stay as they are (FR-VIEW-018).
  ViewState viewForSpread(int spread, {required bool keepZoom}) {
    if (!keepZoom || _atFit) return _fitView(spread);
    final layout = _layout!;
    final cell = layout.spreadRect(spread);
    final current = layout.spreadRect(currentSpread);
    return _userViewInCell(cell, cell.topLeft + offset - current.topLeft);
  }

  ViewState _userViewInCell(Rect cell, Offset target) {
    final visible = visibleRect;
    double place(double value, double start, double end, double extent) =>
        extent >= end - start
        ? (start + end - extent) / 2
        : value.clamp(start, end - extent);
    return (
      zoom: _zoom,
      offset: Offset(
        place(target.dx, cell.left, cell.right, visible.width),
        place(target.dy, cell.top, cell.bottom, visible.height),
      ),
      atFit: false,
    );
  }

  /// Turns the page in a paged layout, towards the left or right of the
  /// screen (FR-VIEW-017, FR-VIEW-019). Returns the view to animate to, or
  /// null at the first or last spread.
  ViewState? turn({required bool towardsLeft}) {
    final layout = _layout;
    if (layout == null || !layout.paged) return null;
    final next = layout.spreadBeside(currentSpread, towardsLeft: towardsLeft);
    if (next == null) return null;
    return viewForSpread(next, keepZoom: _options.keepZoomOnTurn);
  }

  /// Turns to the next or previous page in reading order.
  ViewState? turnPage({required bool forward}) =>
      turn(towardsLeft: forward == _options.rightToLeft);

  /// Where a paged view settles after a gesture that started on
  /// [startSpread] and ended with [velocity] (screen pixels per second): a
  /// quick swipe turns one page, a slow drag stays on the spread under the
  /// middle of the screen. Returns null when nothing needs to move.
  ViewState? settle({required int startSpread, required Offset velocity}) {
    final layout = _layout;
    if (layout == null || !layout.paged || layout.spreadCount == 0) return null;
    var target = currentSpread;
    final zoomedIn = !_atFit && _zoom > 1.05;
    if (target == startSpread && !zoomedIn && velocity.dx.abs() > 600) {
      // A finger moving right reveals the spread on the left.
      target =
          layout.spreadBeside(startSpread, towardsLeft: velocity.dx > 0) ??
          startSpread;
    }
    final view = target == startSpread
        ? _clampedToCell(target)
        : viewForSpread(target, keepZoom: _options.keepZoomOnTurn);
    final same =
        view.atFit == _atFit &&
        (view.zoom - _zoom).abs() < 1e-6 &&
        (view.offset - offset).distance < 0.5;
    return same ? null : view;
  }

  /// The current view moved back inside the cell of [spread].
  ViewState _clampedToCell(int spread) {
    final cell = _layout!.spreadRect(spread);
    if (!_atFit) return _userViewInCell(cell, offset);
    final fit = _fitView(spread);
    if (_fitMode == FitMode.width && visibleRect.height < cell.height) {
      final y = _oy.clamp(cell.top, cell.bottom - visibleRect.height);
      return (zoom: fit.zoom, offset: Offset(fit.offset.dx, y), atFit: true);
    }
    return fit;
  }

  /// Frees memory, keeping only what's on screen on memory pressure.
  /// With [keepVisible] false, rendering stays suspended until [resumeRendering].
  void trimMemory({bool keepVisible = true}) {
    if (!keepVisible && !_renderingSuspended) {
      _renderingSuspended = true;
      _firstRenderGeneration = ++_generation;
      engine.setGeneration(document, _generation);
      _pending.clear();
    }
    cache.evict(keep: keepVisible ? visibleKeys() : const {}, targetBytes: 0);
    repaint.value++;
  }

  /// Recreates the visible previews and tiles after returning to the app.
  void resumeRendering() {
    if (!_renderingSuspended) return;
    _renderingSuspended = false;
    _ensure();
    repaint.value++;
  }

  /// Keys of the images the screen shows now.
  Set<String> visibleKeys() {
    final layout = _layout;
    if (layout == null) return const {};
    final visible = visibleRect;
    return {
      for (final page in layout.pagesIn(visible)) ...[
        'p:$page',
        for (final tool in InkTool.values)
          if (cache.contains(_inkPreviewKey(page, tool)))
            _inkPreviewKey(page, tool),
        for (final tile in _tiles(page, visible)) ...[
          tile.key,
          for (final tool in InkTool.values)
            if (cache.contains(_inkKey(tile.key, tool)))
              _inkKey(tile.key, tool),
        ],
      ],
    };
  }

  Iterable<TileSpec> _tiles(int page, Rect area) => tilesFor(
    _layout!,
    page,
    bucket: bucket,
    devicePixelRatio: _devicePixelRatio,
    visible: area,
  );

  /// Tiles of [page] at the current bucket inside the screen; for painting.
  Iterable<TileSpec> visibleTiles(int page) => _tiles(page, visibleRect);

  void _changed() {
    _clamp();
    _ensure();
    repaint.value++;
    _publishPage();
  }

  bool _pagePending = false;

  /// Updates [page]. [resize] runs while the view is laid out, when
  /// listeners must not rebuild, so the new page is published after that
  /// frame (a restored position or a rotation can change it).
  void _publishPage() {
    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase != SchedulerPhase.persistentCallbacks) {
      page.value = currentPage;
      return;
    }
    if (_pagePending) return;
    _pagePending = true;
    binding.addPostFrameCallback((_) {
      _pagePending = false;
      if (!_disposed) page.value = currentPage;
    });
  }

  void _clamp() {
    final layout = _layout;
    if (layout == null) return;
    final visible = visibleRect;
    final content = layout.contentSize;
    _ox = visible.width >= content.width
        ? -(visible.width - content.width) / 2
        : _ox.clamp(0, content.width - visible.width);
    if (layout.paged && layout.pageCount > 0) {
      // Up and down, a paged view moves only within its pages: a page that
      // fits stays still, even when its screen-sized cell is a little
      // taller than the view (fit width). Sideways moves turn pages.
      final pages = layout
          .pagesOf(layout.spreadOf(layout.pageAt(visible.center)))
          .map(layout.pageRect)
          .reduce((first, second) => first.expandToInclude(second));
      _oy = visible.height >= pages.height
          ? pages.center.dy - visible.height / 2
          : _oy.clamp(pages.top, pages.bottom - visible.height);
      return;
    }
    _oy = visible.height >= content.height
        ? -(visible.height - content.height) / 2
        : _oy.clamp(0, content.height - visible.height);
  }

  /// Loads what drawing the annotations of [page] needs: the annotations and
  /// the page's details. After a page change the annotations are still
  /// loaded, but the details are not.
  void _loadAnnotations(int page) {
    if (annotations.isLoaded(page) && _resolvedDetails.containsKey(page)) {
      return;
    }
    unawaited(
      pageDetails(page)
          .then((_) async {
            if (_disposed) return;
            if (!annotations.isLoaded(page)) return annotations.load(page);
            _ensureInk();
            repaint.value++;
          })
          .catchError((Object _) {}),
    );
  }

  /// While pinching: only the previews of the pages on screen, in the
  /// current generation, so the engine is not asked again on every event
  /// (#201). Tiles wait for the fingers to lift.
  void _ensureWhilePinching(PageLayout layout) {
    final visible = visibleRect;
    final visiblePages = layout.pagesIn(visible).toList();
    _loadVisibleDetails();
    for (final page in visiblePages) {
      _loadAnnotations(page);
      _request(previewFor(layout, page), RenderPriority.visiblePreview);
    }
    // Ink previews of the pages on screen, which a pinch still makes.
    _inkWanted = [for (final page in visiblePages) ..._tiles(page, visible)];
    _ensureInk();
  }

  /// Asks the engine for what the screen needs, most urgent first: visible
  /// previews, visible tiles, then one screen ahead in both directions.
  void _ensure() {
    final layout = _layout;
    if (_disposed ||
        _renderingSuspended ||
        layout == null ||
        layout.pageCount == 0) {
      return;
    }
    if (_pinching) {
      _ensureWhilePinching(layout);
      return;
    }
    _generation++;
    engine.setGeneration(document, _generation);
    final visible = visibleRect;
    // One screen ahead in both directions of the layout.
    final near = layout is ContinuousLayout
        ? Rect.fromLTRB(
            visible.left,
            visible.top - visible.height,
            visible.right,
            visible.bottom + visible.height,
          )
        : Rect.fromLTRB(
            visible.left - visible.width,
            visible.top,
            visible.right + visible.width,
            visible.bottom,
          );
    final visiblePages = layout.pagesIn(visible).toList();
    _loadVisibleDetails();
    for (final page in visiblePages) {
      _loadAnnotations(page);
    }
    for (final page in visiblePages) {
      _request(previewFor(layout, page), RenderPriority.visiblePreview);
    }
    for (final page in visiblePages) {
      for (final tile in _tiles(page, visible)) {
        _request(tile, RenderPriority.visibleTile);
      }
    }
    final nearPages = layout.pagesIn(near).toList();
    final nearTiles = [for (final page in nearPages) ..._tiles(page, near)];
    // What was loaded ahead and then dropped for the budget is not asked
    // for again while it stays ahead: on every step of a pan it would be
    // made and dropped again, which kept the engine and the raster thread
    // busy and slowed panning when zoomed in (#175). Once it leaves the
    // area ahead, or comes on screen, it is asked for again.
    final visibleTiles = {
      for (final page in visiblePages)
        for (final tile in _tiles(page, visible)) tile.key,
    };
    final ahead = {
      for (final page in nearPages) previewFor(layout, page).key,
      for (final tile in nearTiles) tile.key,
    }..removeAll(visibleTiles);
    for (final page in visiblePages) {
      ahead.remove(previewFor(layout, page).key);
    }
    _loadedAhead.retainAll(ahead);
    for (final page in nearPages) {
      _request(previewFor(layout, page), RenderPriority.nearPreview);
    }
    for (final tile in nearTiles) {
      _request(tile, RenderPriority.nearTile);
    }
    _inkWanted = [
      for (final page in visiblePages) ..._tiles(page, visible),
      ...nearTiles,
    ];
    // The same for ink: what was rasterised stays tried while it is still
    // wanted off screen; on screen, a dropped ink tile is made again once
    // (the budget keeps what the screen shows).
    final inkAhead = {
      for (final tile in nearTiles)
        if (!visibleTiles.contains(tile.key))
          for (final tool in InkTool.values) _inkKey(tile.key, tool),
      for (final page in nearPages)
        if (!visiblePages.contains(page))
          for (final tool in InkTool.values) _inkPreviewKey(page, tool),
    };
    _inkTried.retainWhere(
      (key) => inkAhead.contains(key) || cache.contains(key),
    );
    _ensureInk();
  }

  /// Keys loaded into the cache while they were ahead of the screen
  /// (see [_ensure]).
  final _loadedAhead = <String>{};

  void _request(TileSpec spec, RenderPriority priority) {
    if (_renderingSuspended || cache.use(spec.key) != null) return;
    // Loaded ahead and dropped for the budget since (see [_ensure]).
    if (_loadedAhead.contains(spec.key)) return;
    // A request from an older generation will be dropped as stale, so ask
    // again for anything that is still needed now.
    final pending = _pending[spec.key];
    if (pending != null &&
        (pending.generation == _generation || pending.kept)) {
      return;
    }
    _pending[spec.key] = (
      generation: _generation,
      kept: priority.keptWhenStale,
    );
    final request = spec.request(
      document,
      priority: priority,
      generation: _generation,
      annotations: !allAnnotationsHidden.value,
    );
    unawaited(_load(spec.key, request, _layoutEpoch));
  }

  Future<void> _load(String key, RenderRequest request, int epoch) async {
    try {
      final result = await engine.render(request);
      if (_disposed ||
          request.generation < _firstRenderGeneration ||
          result is! RenderedBitmap) {
        return;
      }
      final image = await _decode(result);
      if (_disposed ||
          request.generation < _firstRenderGeneration ||
          (epoch != _layoutEpoch && key.startsWith('t:'))) {
        image.dispose();
        return;
      }
      cache.put(key, image);
      if (request.priority
          case RenderPriority.nearPreview || RenderPriority.nearTile) {
        _loadedAhead.add(key);
      }
      cache.evict(keep: visibleKeys());
      repaint.value++;
    } on Object catch (error) {
      // A damaged page stays blank; the rest of the document still reads.
      if (!_disposed) debugPrint('Doxa: render of $key failed: $error');
    } finally {
      if (_pending[key]?.generation == request.generation) {
        _pending.remove(key);
      }
    }
  }

  void dispose() {
    _textBoxFonts?.removeListener(_fontsChanged);
    _disposed = true;
    cache.clear();
    repaint.dispose();
    annotationsChanged.dispose();
    allAnnotationsHidden.dispose();
    liveStroke.dispose();
    eraserCursor.dispose();
    eraserPreview.dispose();
    liveShape.dispose();
    liveCorners.dispose();
    lassoOverlay.dispose();
    page.dispose();
    history.dispose();
    _pagesChanged.dispose();
  }
}
