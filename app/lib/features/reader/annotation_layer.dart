// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_ink/doxa_ink.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show HSLColor;

/// Rasterises a recorded ink tile; tests pass a synchronous one.
typedef InkRasterizer = Future<ui.Image> Function(
  ui.Picture picture,
  int width,
  int height,
);

/// Rasterises off the frame, on the raster thread.
Future<ui.Image> rasterizeInk(ui.Picture picture, int width, int height) =>
    picture.toImage(width, height);

/// The colour of a markup or ink without `/C`.
const defaultAnnotationColor = 0xFFD400;

/// The annotations of one open document, loaded page by page from the
/// engine (FR-ANNO-002). The reader draws Doxa's own from here; tiles hold
/// everything else (ADR-0005 §3–4).
final class DocumentAnnotations {
  DocumentAnnotations(this._engine, this._document);

  final PdfEngine _engine;
  final DocumentHandle _document;
  final _store = AnnotationStore();
  final _loads = <int, Future<void>>{};
  final _loaded = <int>{};

  /// Counts page changes: what was read before one is for old indexes.
  int _epoch = 0;
  Completer<void>? _held;

  /// Makes [load] wait until [release]: while the engine's pages change,
  /// the indexes here and there differ.
  void hold() => _held ??= Completer<void>();

  void release() {
    _held?.complete();
    _held = null;
  }

  /// Called with the pages whose annotations changed.
  void Function(Set<int> pages)? onChanged;

  bool isLoaded(int page) => _loaded.contains(page);

  /// How many pages have their annotations loaded.
  int get loadedPages => _loaded.length;

  /// Every loaded annotation, page by page.
  Iterable<Annotation> get all => [
    for (final page in _store.pageIndexes) ..._store.page(page).values,
  ];

  /// Loads the annotations of [page] once. A damaged page has none.
  Future<void> load(int page) => _loads[page] ??= () async {
    final epoch = _epoch;
    while (_held != null) {
      await _held!.future;
    }
    // The page this was asked for may be another one now.
    if (epoch != _epoch) return;
    List<Annotation> annotations;
    try {
      annotations = await _engine.annotations(_document, page);
    } on PdfEngineException {
      annotations = const [];
    }
    if (epoch != _epoch) return;
    // A command may have added to the page while it loaded.
    final known = _store.page(page);
    final fresh = [
      for (final a in annotations)
        if (!known.containsKey(a.id)) a,
    ];
    if (fresh.isNotEmpty) _store.apply(AddAnnotations(fresh));
    _loaded.add(page);
    onChanged?.call({page});
  }();

  /// The annotations of [page] by id.
  Map<String, Annotation> page(int page) => _store.page(page);

  /// Doxa's own annotations of [page] that are shown, which the reader
  /// draws itself.
  Iterable<Annotation> drawn(int page) =>
      _store.page(page).values.where((a) => a.byDoxa && !a.isHidden);

  /// Applies [command] (an edit or its undo) to what the reader draws.
  void apply(AnnotationCommand command) {
    _store.apply(command);
    if (movesPages(command)) _movePages(command);
    onChanged?.call(command.pageIndexes);
  }

  void _movePages(AnnotationCommand command) {
    _epoch++;
    var loaded = {..._loaded};
    for (final step in commandSteps(command)) {
      loaded = {
        for (final page in loaded) ?shiftPage(step, page),
        // A new page has no annotations to load.
        if (step case InsertPages(:final index, :final pages))
          for (var i = 0; i < pages.length; i++) index + i,
      };
    }
    _loaded
      ..clear()
      ..addAll(loaded);
    _loads
      ..clear()
      ..addAll({for (final page in loaded) page: Future.value()});
  }
}

/// The matrix from PDF user space of a page to document units, for a page
/// at [pageRect] with [transform] (which maps user space to view units
/// relative to the page's top-left corner).
Float64List userToDocumentMatrix(PageTransform transform, ui.Rect pageRect) {
  final (ox, oy) = transform.toView(const PdfPoint(0, 0));
  final (xx, xy) = transform.toView(const PdfPoint(1, 0));
  final (yx, yy) = transform.toView(const PdfPoint(0, 1));
  return Float64List.fromList([
    xx - ox, xy - oy, 0, 0, //
    yx - ox, yy - oy, 0, 0,
    0, 0, 1, 0,
    ox + pageRect.left, oy + pageRect.top, 0, 1,
  ]);
}

final _markupShapes = Expando<ui.Path>('markup shape');
final _inkShapes = Expando<ui.Path>('ink shape');

ui.Color annotationColor(Annotation annotation) {
  final rgb = annotation.color ?? defaultAnnotationColor;
  return ui.Color(0xFF000000 | rgb).withValues(alpha: annotation.opacity);
}

/// How Doxa's annotations are drawn on a tinted page (FR-VIEW-005, #169).
/// Only the screen changes; the PDF keeps their real colours.
///
/// The rule follows the page's colour, not the mode's name, so a custom
/// scheme behaves like the mode it resembles:
/// - On a light page (normal, sepia, a light custom scheme) colours stay
///   as they are, and highlights multiply, as on paper.
/// - On a dark page (night, a dark custom scheme) a dark stroke turns
///   light with its hue kept (black ink turns white, navy turns light
///   blue), and a highlight turns into a dark band of its hue that
///   brightens what is under it (Screen), so the light text stays legible.
@immutable
final class AnnotationTint {
  /// Colours as they are.
  const AnnotationTint.light() : dark = false;

  /// The tint for a page whose paper shows as [page].
  AnnotationTint.forPage(ui.Color page)
    : dark = page.computeLuminance() < darkPageLuminance;

  /// Below this relative luminance a page counts as dark (mid grey is
  /// about 0.2).
  static const darkPageLuminance = 0.2;

  final bool dark;

  /// The colour of a line: ink, underline, strikeout, squiggly.
  ui.Color stroke(ui.Color colour) {
    if (!dark) return colour;
    final hsl = HSLColor.fromColor(colour);
    if (hsl.lightness >= 0.5) return colour;
    return hsl.withLightness(1 - hsl.lightness).toColor();
  }

  /// How light a highlight's band is on a dark page: dark enough to read
  /// as a band of its hue behind light text (maintainer's tablet check).
  static const darkHighlightLightness = 0.22;

  /// The colour of a highlight or highlighter stroke.
  ui.Color highlight(ui.Color colour) {
    if (!dark) return colour;
    final hsl = HSLColor.fromColor(colour);
    return hsl
        .withLightness(darkHighlightLightness)
        .withSaturation(math.max(hsl.saturation, 0.6))
        .toColor();
  }

  /// How a highlight is laid on the page: it darkens a light page and
  /// lightens a dark one, never covering the text.
  ui.BlendMode get highlightBlend =>
      dark ? ui.BlendMode.screen : ui.BlendMode.multiply;

  @override
  bool operator ==(Object other) =>
      other is AnnotationTint && other.dark == dark;

  @override
  int get hashCode => dark.hashCode;
}

/// Paints [markup] in PDF user space (the canvas maps user space to the
/// screen): a highlight with [AnnotationTint.highlightBlend] so the text
/// under it stays legible (FR-MARK-001), lines in their stroke colour.
void paintMarkup(
  ui.Canvas canvas,
  TextMarkup markup, [
  AnnotationTint tint = const AnnotationTint.light(),
]) {
  final path = _markupShapes[markup] ??= markupPath(markup);
  final colour = annotationColor(markup);
  final highlight = markup.kind == MarkupKind.highlight;
  canvas.drawPath(
    path,
    ui.Paint()
      ..color = highlight ? tint.highlight(colour) : tint.stroke(colour)
      ..blendMode = highlight || !tint.dark
          ? tint.highlightBlend
          : ui.BlendMode.srcOver,
  );
}

/// The filled shape of [markup] in PDF user space: the quads of a
/// highlight, or a band along each quad for the other kinds. Each quad
/// runs p1–p2 along its top edge and p3–p4 along its bottom edge.
ui.Path markupPath(TextMarkup markup) {
  final path = ui.Path();
  for (final q in markup.quads) {
    // Fractions of the quad's height, from its bottom edge up.
    PdfPoint at(PdfPoint bottom, PdfPoint top, double f) => PdfPoint(
      bottom.x + (top.x - bottom.x) * f,
      bottom.y + (top.y - bottom.y) * f,
    );
    void band(double from, double to) => path.addPolygon([
      for (final p in [
        at(q.p3, q.p1, from),
        at(q.p4, q.p2, from),
        at(q.p4, q.p2, to),
        at(q.p3, q.p1, to),
      ])
        ui.Offset(p.x, p.y),
    ], true);
    const line = TextMarkup.defaultLineWeight;
    switch (markup.kind) {
      // An area highlight has the fixed corners its appearance has in
      // other readers (FR-MARK-009, ADR-0017).
      case MarkupKind.highlight when markup.area:
        _roundedHighlight(path, q, radius: TextMarkup.areaCornerRadius);
      case MarkupKind.highlight:
        _roundedHighlight(path, q);
      case MarkupKind.underline:
      case MarkupKind.squiggly:
        _markupLine(path, q, markup);
      case MarkupKind.strikeOut:
        band(0.5 - line / 2, 0.5 + line / 2);
    }
  }
  return path;
}

/// Rounds the corners along the quad's own edges in PDF user space.
///
/// The radius is a fifth of the quad's height, as a text highlight, or
/// [radius]; never more than half the shorter side.
void _roundedHighlight(ui.Path path, PdfQuad q, {double? radius}) {
  final corners = [
    for (final p in [q.p1, q.p3, q.p4, q.p2]) ui.Offset(p.x, p.y),
  ];
  final edges = List.generate(
    corners.length,
    (i) => corners[(i + 1) % corners.length] - corners[i],
  );
  final lengths = edges.map((edge) => edge.distance).toList();
  final r = math.min(
    radius ?? lengths.first * 0.2,
    lengths.reduce(math.min) / 2,
  );
  if (!(r > 0)) return;
  final insets = [
    for (final (i, edge) in edges.indexed) edge * (r / lengths[i]),
  ];
  for (final (i, corner) in corners.indexed) {
    final start = corner - insets[(i + corners.length - 1) % corners.length];
    final end = corner + insets[i];
    if (i == 0) {
      path.moveTo(start.dx, start.dy);
    } else {
      path.lineTo(start.dx, start.dy);
    }
    path.conicTo(corner.dx, corner.dy, end.dx, end.dy, math.sqrt1_2);
  }
  path.close();
}

/// Draws in quad-relative coordinates so every segment stays inside its quad.
void _markupLine(ui.Path path, PdfQuad q, TextMarkup markup) {
  ui.Offset offset(PdfPoint p) => ui.Offset(p.x, p.y);
  final left = offset(q.p3), right = offset(q.p4);
  final topLeft = offset(q.p1), topRight = offset(q.p2);
  final height = (topLeft - left).distance;
  final length = (right - left).distance;
  if (!(height > 0 && length > 0 && height.isFinite && length.isFinite)) return;

  ui.Offset at(double t, double f) {
    final bottom = ui.Offset.lerp(left, right, t)!;
    final top = ui.Offset.lerp(topLeft, topRight, t)!;
    return ui.Offset.lerp(bottom, top, f)!;
  }

  final squiggly = markup.kind == MarkupKind.squiggly;
  final steps = squiggly ? math.max(2, (length / (height / 4)).round()) : 1;
  double base(double t) {
    if (!squiggly) return 0;
    final phase = (t * steps) % 2;
    return 0.12 * (phase <= 1 ? phase : 2 - phase);
  }

  final weight = markup.lineWeight;
  void band(double from, double to) {
    final positions = [
      from,
      for (var i = (from * steps).floor() + 1; i < to * steps; i++) i / steps,
      to,
    ];
    path.addPolygon([
      for (final t in positions) at(t, base(t)),
      for (final t in positions.reversed) at(t, base(t) + weight),
    ], true);
  }

  if (markup.lineStyle == InkLineStyle.solid) {
    band(0, 1);
    return;
  }

  final unit = weight * height / length;
  final dotted = markup.lineStyle == InkLineStyle.dotted;
  final mark = dotted ? unit : 3 * unit;
  final period = mark + 2 * unit;
  for (var from = 0.0; from < 1; from += period) {
    final to = math.min(1.0, from + mark);
    if (!dotted) {
      band(from, to);
      continue;
    }
    final centre = (from + to) / 2;
    final radius = (to - from) / 2;
    final verticalRadius = math.min(weight / 2, radius * length / height);
    final middle = base(centre) + weight / 2;
    // Map the circle into the quad's own frame, including its rotation.
    path.addPolygon([
      for (var i = 0; i < 16; i++)
        at(
          centre + radius * math.cos(i * math.pi / 8),
          middle + verticalRadius * math.sin(i * math.pi / 8),
        ),
    ], true);
  }
}

/// The filled outline of every stroke of [ink], in PDF user space, as one
/// path: where strokes cross, the colour is laid down once.
ui.Path inkPath(InkAnnotation ink) => _inkShapes[ink] ??= () {
  final path = ui.Path();
  for (final stroke in ink.strokes) {
    _addStroke(
      path,
      stroke,
      ink.width,
      ink.tool,
      ink.lineStyle,
      shape: ink.shape,
      arrowTip: ink.arrowTip,
      bothEnds: ink.bothEnds,
    );
  }
  return path;
}();

/// The outline of the strokes of [ink] whose bounds, mapped by
/// [toDocument] (as [userToDocumentMatrix] makes it), overlap [area] in
/// document units; the whole [inkPath] when all of them do.
///
/// A tile draws only the strokes that cross it. Strokes written one after
/// another join one annotation, so a page of handwriting is a few large
/// annotations, and drawing all of their strokes into every tile they
/// touch made rasterising ink tiles slow enough to drop frames while
/// panning (#175). The strokes stay one path, so a translucent
/// highlighter is no darker where its strokes overlap.
ui.Path inkPathWithin(InkAnnotation ink, Float64List toDocument, ui.Rect area) {
  final shapes = _strokeShapes[ink] ??= [
    for (final stroke in ink.strokes)
      () {
        final path = ui.Path();
        _addStroke(
          path,
          stroke,
          ink.width,
          ink.tool,
          ink.lineStyle,
          shape: ink.shape,
          arrowTip: ink.arrowTip,
          bothEnds: ink.bothEnds,
        );
        return (path, path.getBounds());
      }(),
  ];
  final m = toDocument;
  bool crosses(ui.Rect r) {
    // The bounds of the mapped corners (the matrix is affine).
    var left = double.infinity, top = double.infinity;
    var right = double.negativeInfinity, bottom = double.negativeInfinity;
    for (final c in [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight]) {
      final x = m[0] * c.dx + m[4] * c.dy + m[12];
      final y = m[1] * c.dx + m[5] * c.dy + m[13];
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, y);
      bottom = math.max(bottom, y);
    }
    return ui.Rect.fromLTRB(left, top, right, bottom).overlaps(area);
  }

  final picked = [
    for (final (path, bounds) in shapes)
      if (crosses(bounds)) path,
  ];
  if (picked.length == shapes.length) return inkPath(ink);
  final path = ui.Path();
  for (final stroke in picked) {
    path.addPath(stroke, ui.Offset.zero);
  }
  return path;
}

/// The outline of each [LiveStroke], once worked out.
final _livePaths = Expando<ui.Path>('live stroke path');

/// The outlines of each stroke of an ink annotation and their bounds, in
/// PDF user space (see [inkPathWithin]).
final _strokeShapes = Expando<List<(ui.Path, ui.Rect)>>('stroke shapes');

/// Adds the outline of [stroke] to [path], one polygon per dash or dot, as
/// the engine builds its appearance stream (`splitStroke`). Dots are round
/// for both tools.
void _addStroke(
  ui.Path path,
  InkStroke stroke,
  double width,
  InkTool tool,
  InkLineStyle lineStyle, {
  InkShape? shape,
  ArrowTip arrowTip = ArrowTip.filled,
  bool bothEnds = false,
}) {
  final arrow = shape == InkShape.arrow
      ? arrowGeometry(
          stroke.points.first,
          stroke.points.last,
          width,
          arrowTip: arrowTip,
          bothEnds: bothEnds,
        )
      : null;
  final dotted = lineStyle == InkLineStyle.dotted;
  final points = arrow == null
      ? stroke.points
      : [arrow.shaftStart, arrow.shaftEnd];
  final List<double> widths;
  if (arrow == null) {
    widths = strokeWidths(stroke, width, tool);
  } else {
    final shaftWidth = dotted ? arrow.dotWidth : width;
    widths = [shaftWidth, shaftWidth];
    for (final contour in arrow.contours) {
      path.addPolygon([for (final p in contour) ui.Offset(p.x, p.y)], true);
    }
  }
  for (final piece in splitStroke(points, widths, lineStyle, width)) {
    final outline = strokeOutline(
      piece.points,
      piece.widths,
      roundCaps: dotted || (arrow == null && tool == InkTool.pen),
    );
    // The single-point dots need the same winding as the arrowhead.
    final polygon = arrow != null && dotted ? outline.reversed : outline;
    path.addPolygon([for (final p in polygon) ui.Offset(p.x, p.y)], true);
  }
}

/// The paint of [ink] under [tint]: the highlighter's layer is composited
/// with [AnnotationTint.highlightBlend] (FR-INK-004), so here both draw
/// normally.
ui.Paint inkPaint(
  Annotation ink, [
  AnnotationTint tint = const AnnotationTint.light(),
]) {
  final colour = annotationColor(ink);
  final highlighter = ink is InkAnnotation && ink.tool == InkTool.highlighter;
  return ui.Paint()
    ..color = highlighter ? tint.highlight(colour) : tint.stroke(colour);
}

/// Where the eraser is under the pen while erasing: its circle in PDF user
/// space of [page] (FR-INK-005).
typedef EraserCursor = ({int page, PdfPoint centre, double radius});

/// What the eraser will leave, shown until the pen lifts (FR-INK-005): the
/// touched annotations of [page] as they were ([original], drawn faint)
/// and as they will be ([kept], drawn as usual over them).
typedef EraserPreview = ({
  int page,
  List<Annotation> original,
  List<Annotation> kept,
});

/// The lasso on screen (FR-INK-008), in PDF user space of [page]: the
/// path being drawn, the selection's [box] (its four corners in order,
/// turned with the selection) and the selected annotations as they are
/// being moved ([moving], hidden from the page meanwhile).
typedef LassoOverlay = ({
  int page,
  List<PdfPoint> path,
  List<PdfPoint>? box,
  List<Annotation> moving,
});

/// Where the rotation handle of a selection box sits on screen: beyond the
/// middle of its top edge ([corners] 0 and 1), away from its centre.
ui.Offset lassoRotateHandle(List<ui.Offset> corners) {
  final top = (corners[0] + corners[1]) / 2;
  final centre = corners.reduce((a, b) => a + b) / corners.length.toDouble();
  final out = top - centre;
  final length = out.distance;
  return length == 0
      ? top - const ui.Offset(0, lassoHandleReach)
      : top + out / length * lassoHandleReach;
}

/// How far the rotation handle sits from the box, in logical pixels.
const lassoHandleReach = 28.0;

/// A stroke being drawn, before it becomes ink (ADR-0006): kept in PDF user
/// space of its page.
@immutable
final class LiveStroke {
  const LiveStroke({
    required this.pageIndex,
    required this.points,
    this.pressures,
    required this.width,
    this.tool = InkTool.pen,
    this.color = 0x000000,
    this.opacity = 1,
    this.lineStyle = InkLineStyle.solid,
  });

  final int pageIndex;
  final List<PdfPoint> points;
  final List<double>? pressures;
  final double width;
  final InkTool tool;
  final int color;
  final double opacity;
  final InkLineStyle lineStyle;

  /// The stroke's outline as the committed ink will draw it ([inkPath]),
  /// worked out once: the painter repaints for other layers too.
  ui.Path path() => _livePaths[this] ??= _outline();

  ui.Path _outline() {
    final path = ui.Path();
    if (points.isEmpty) return path;
    _addStroke(
      path,
      InkStroke(points, pressures: pressures),
      width,
      tool,
      lineStyle,
    );
    return path;
  }

  ui.Paint paint([AnnotationTint tint = const AnnotationTint.light()]) {
    final colour = ui.Color(0xFF000000 | color).withValues(alpha: opacity);
    final highlighter = tool == InkTool.highlighter;
    return ui.Paint()
      ..color = highlighter ? tint.highlight(colour) : tint.stroke(colour)
      ..blendMode = highlighter ? tint.highlightBlend : ui.BlendMode.srcOver;
  }
}

/// The side of a sticky note's icon on screen, in logical pixels: the same
/// at every zoom (FR-NOTE-001, `/NoZoom`).
const noteIconSize = 28.0;

/// The side of the mark of a markup with a note (FR-NOTE-002) on screen, in
/// logical pixels: smaller than a sticky note, the same at every zoom.
const markupNoteIconSize = 18.0;

/// How opaque the mark of a markup's note is: it sits over the start of the
/// text and must leave it readable (maintainer decision 2026-12-10).
const markupNoteOpacity = 0.5;

/// Draws the mark of a markup with a note (FR-NOTE-002) in [box]: a circle
/// in [colour] with an ellipsis, unlike a sticky note's bubble.
void paintMarkupNoteIcon(ui.Canvas canvas, ui.Rect box, ui.Color colour) {
  const outline = ui.Color(0xFF595E6B);
  final layer = ui.Paint()
    ..color = const ui.Color(0xFF000000).withValues(alpha: markupNoteOpacity);
  final radius = box.width / 2;
  canvas
    ..saveLayer(box.inflate(1), layer)
    ..drawCircle(box.center, radius * 0.92, ui.Paint()..color = colour)
    ..drawCircle(
      box.center,
      radius * 0.92,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = box.width * 0.07
        ..color = outline,
    );
  final dot = ui.Paint()..color = outline;
  for (final dx in const [-0.24, 0.0, 0.24]) {
    canvas.drawCircle(
      box.center + ui.Offset(dx * box.width, 0),
      box.width * 0.065,
      dot,
    );
  }
  canvas.restore();
}

/// Whether [markup] carries a note (FR-NOTE-002): `/Contents` with more
/// than blanks.
bool hasMarkupNote(TextMarkup markup) =>
    markup.contents?.trim().isNotEmpty ?? false;

/// The speech bubble of a sticky note (FR-NOTE-001) in [box], y down: the
/// shape Doxa writes as the note's appearance, so every reader shows the
/// same icon (ADR-0005 §5).
ui.Path noteBubblePath(ui.Rect box) {
  // The appearance stream's fractions, with y measured from the top.
  ui.Offset p(double fx, double fy) =>
      ui.Offset(box.left + fx * box.width, box.top + (1 - fy) * box.height);
  final start = p(0.15, 0.30);
  final path = ui.Path()..moveTo(start.dx, start.dy);
  void curve(ui.Offset a, ui.Offset b, ui.Offset c) =>
      path.cubicTo(a.dx, a.dy, b.dx, b.dy, c.dx, c.dy);
  void line(ui.Offset a) => path.lineTo(a.dx, a.dy);
  curve(p(0.05, 0.30), p(0.05, 0.40), p(0.05, 0.40));
  line(p(0.05, 0.85));
  curve(p(0.05, 0.95), p(0.15, 0.95), p(0.15, 0.95));
  line(p(0.85, 0.95));
  curve(p(0.95, 0.95), p(0.95, 0.85), p(0.95, 0.85));
  line(p(0.95, 0.40));
  curve(p(0.95, 0.30), p(0.85, 0.30), p(0.85, 0.30));
  line(p(0.40, 0.30));
  line(p(0.15, 0.05));
  return path..close();
}

/// Draws a sticky note's icon in [box]: the bubble in [colour] with a grey
/// outline and three lines of "text", as its appearance stream does.
void paintNoteIcon(ui.Canvas canvas, ui.Rect box, ui.Color colour) {
  const outline = ui.Color(0xFF595E6B);
  final bubble = noteBubblePath(box);
  canvas
    ..drawPath(bubble, ui.Paint()..color = colour)
    ..drawPath(
      bubble,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeJoin = ui.StrokeJoin.round
        ..strokeWidth = box.width * 0.05
        ..color = outline,
    );
  final lines = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeCap = ui.StrokeCap.round
    ..strokeWidth = box.width * 0.05
    ..color = outline;
  for (final fy in const [0.78, 0.63, 0.48]) {
    final y = box.top + (1 - fy) * box.height;
    canvas.drawLine(
      ui.Offset(box.left + 0.22 * box.width, y),
      ui.Offset(box.left + 0.78 * box.width, y),
      lines,
    );
  }
}
