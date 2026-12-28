// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

import 'annotation_id.dart';
import 'geometry.dart';

/// How Doxa marks the annotations it owns (ADR-0005 §5): an `/NM` made of
/// [idPrefix] and a UUID v4, plus the private key [versionKey]. Both must
/// be present. An `/NM` with the prefix alone, which another app could
/// copy, does not make an annotation Doxa's.
abstract final class DoxaMarker {
  /// The start of the `/NM` of every annotation Doxa creates.
  static const idPrefix = 'doxa:';

  /// The private key Doxa writes into every annotation it creates. Its
  /// value is [version], a text string.
  static const versionKey = 'DoxaVersion';

  /// The version of what Doxa writes, raised when that changes (for
  /// example the `/DoxaPressure` encoding).
  static const version = '1';

  /// The private key with the raw pressure of Doxa's ink ([PressureCodec]).
  static const pressureKey = 'DoxaPressure';

  /// The private key with the [InkShape] name, absent for freehand ink.
  static const shapeKey = 'DoxaShape';

  static const arrowTipKey = 'DoxaArrowTip';
  static const arrowEndsKey = 'DoxaArrowEnds';

  /// The private key with the [InkTool] name of Doxa's ink. Without it,
  /// ink is drawn by the pen.
  static const toolKey = 'DoxaTool';

  /// The private key with Doxa's [InkLineStyle] name, absent for solid.
  static const lineStyleKey = 'DoxaLineStyle';

  /// The private key with the markup thickness as a fraction of its line height.
  static const lineWeightKey = 'DoxaLineWeight';

  /// The private key with the text a markup covers (FR-MARK-010). It is
  /// not `/Contents`, which other readers show as the note and which holds
  /// the user's note on the markup (FR-NOTE-002).
  static const textKey = 'DoxaText';

  /// The private key that marks an area highlight ([TextMarkup.area]),
  /// a rectangle drawn over a region rather than over text (FR-MARK-009).
  static const areaKey = 'DoxaArea';

  /// The private key with the colour of Doxa's notes and shapes as six hex
  /// digits. PDFium reads `/C` only while an annotation has no appearance,
  /// and Doxa writes one for these.
  static const colorKey = 'DoxaColor';

  /// The private key with the fill of Doxa's shapes as six hex
  /// digits, absent for no fill.
  static const fillKey = 'DoxaFill';

  /// The private key with the symbol or text of Doxa's stamps
  /// (FR-NOTE-006): `symbol:<name>` or `text:<the text>`.
  static const stampKey = 'DoxaStamp';

  /// The private key with [StampAnnotation.rotation], when it is not 0.
  static const stampRotationKey = 'DoxaStampRotation';

  /// The start of a [stampKey] value for a [StampSymbol].
  static const stampSymbolPrefix = 'symbol:';

  /// The start of a [stampKey] value for a text stamp.
  static const stampTextPrefix = 'text:';

  /// A new `/NM` for an annotation Doxa creates.
  static String newId() => '$idPrefix${AnnotationId.generate()}';

  /// Whether [nm] is shaped like an id that Doxa creates.
  static bool isDoxaId(String? nm) =>
      nm != null &&
      nm.startsWith(idPrefix) &&
      AnnotationId.isValid(nm.substring(idPrefix.length));

  /// Whether an annotation with this `/NM` and [versionKey] value is
  /// Doxa's own.
  static bool owns({required String? nm, required String? versionValue}) =>
      isDoxaId(nm) && versionValue != null && versionValue.isNotEmpty;
}

/// The text markup subtypes Doxa creates and edits (FR-MARK-001).
enum MarkupKind {
  highlight('Highlight'),
  underline('Underline'),
  squiggly('Squiggly'),
  strikeOut('StrikeOut');

  const MarkupKind(this.subtype);

  /// The PDF `/Subtype` name, without the slash.
  final String subtype;

  /// Whether this markup supports a custom line style and thickness.
  bool get supportsLineStyle => this == underline || this == squiggly;

  /// The line styles this markup can take: a broken wave reads poorly, so
  /// a squiggly is always solid and only its thickness changes (#281).
  List<InkLineStyle> get lineStyles => switch (this) {
    underline => InkLineStyle.values,
    _ => const [InkLineStyle.solid],
  };

  /// The kind for a PDF `/Subtype` name, or null for any other subtype.
  static MarkupKind? fromSubtype(String subtype) {
    for (final kind in values) {
      if (kind.subtype == subtype) return kind;
    }
    return null;
  }
}

/// Which ink tool drew an Ink annotation: the pen, or the highlighter pen
/// (semi-transparent, flat tip, Multiply; FR-INK-004).
enum InkTool { pen, highlighter }

/// One annotation of a page, in PDF user space (y grows upwards).
///
/// Only the keys Doxa reads or changes are modelled. Every other key of an
/// annotation, including the unknown keys and the appearance streams of
/// annotations made by other apps, stays in the PDF: the engine patches the
/// keys it changes and never rebuilds an annotation from this model
/// (FR-ANNO-002, `docs/plan/03-architecture.md` §5).
sealed class Annotation {
  const Annotation({
    required this.id,
    required this.pageIndex,
    required this.rect,
    this.color,
    this.opacity = 1,
    this.author,
    this.contents,
    this.modified,
    this.flags = printFlag,
    this.byDoxa = false,
  });

  /// The PDF `/F` bit that makes an annotation print (bit 3).
  static const printFlag = 4;

  /// The PDF `/F` bit that hides an annotation (bit 2).
  static const hiddenFlag = 2;

  /// The PDF `/F` bit that keeps an annotation's size on screen at every
  /// zoom (bit 4), as sticky note icons are drawn.
  static const noZoomFlag = 8;

  /// The PDF `/F` bit that keeps an annotation upright when the page is
  /// rotated (bit 5).
  static const noRotateFlag = 16;

  /// The PDF `/F` bit that stops an annotation from being moved, resized
  /// or deleted (bit 8, FR-ANNO-008).
  static const lockedFlag = 128;

  /// `/NM`. A foreign annotation without one gets an id in memory only,
  /// written to the file only when that annotation is edited.
  final String id;
  final int pageIndex;

  /// `/Rect`.
  final PdfRect rect;

  /// `/C` as 0xRRGGBB, or null where the annotation has no colour.
  final int? color;

  /// `/CA`, from 0 to 1.
  final double opacity;

  /// `/T`.
  final String? author;

  /// `/Contents`.
  final String? contents;

  /// `/M`.
  final DateTime? modified;

  /// `/F`.
  final int flags;

  /// Whether Doxa created it ([DoxaMarker]). Doxa draws its own
  /// annotations itself and hides them in the render instance (ADR-0005).
  final bool byDoxa;

  /// The `/Subtype` name, without the slash.
  String get subtype;

  bool get isHidden => flags & hiddenFlag != 0;

  /// Locked against moving, resizing, restyling and deleting (FR-ANNO-008);
  /// only its flags may change, to unlock it.
  bool get isLocked => flags & lockedFlag != 0;

  bool _sameBase(Annotation other) =>
      id == other.id &&
      pageIndex == other.pageIndex &&
      rect == other.rect &&
      color == other.color &&
      opacity == other.opacity &&
      author == other.author &&
      contents == other.contents &&
      modified == other.modified &&
      flags == other.flags &&
      byDoxa == other.byDoxa;

  int get _baseHash => Object.hash(
    id,
    pageIndex,
    rect,
    color,
    opacity,
    author,
    contents,
    modified,
    flags,
    byDoxa,
  );
}

/// [a] on [pageIndex], every other field unchanged. A positional id made
/// from [a]'s page, `page<old page>-annot<digits>`, follows to the new page;
/// any other id, including a real `/NM` that looks similar, stays.
Annotation onPage(Annotation a, int pageIndex) {
  final id = annotationIdOnPage(a.id, a.pageIndex, pageIndex);
  return switch (a) {
    TextMarkup a => TextMarkup(
      id: id,
      pageIndex: pageIndex,
      kind: a.kind,
      quads: a.quads,
      rect: a.rect,
      text: a.text,
      area: a.area,
      lineStyle: a.lineStyle,
      lineWeight: a.lineWeight,
      color: a.color,
      opacity: a.opacity,
      author: a.author,
      contents: a.contents,
      modified: a.modified,
      flags: a.flags,
      byDoxa: a.byDoxa,
    ),
    InkAnnotation a => InkAnnotation(
      id: id,
      pageIndex: pageIndex,
      rect: a.rect,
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
      author: a.author,
      contents: a.contents,
      modified: a.modified,
      flags: a.flags,
      byDoxa: a.byDoxa,
    ),
    TextNote a => TextNote.fromRect(
      id: id,
      pageIndex: pageIndex,
      rect: a.rect,
      color: a.color,
      opacity: a.opacity,
      author: a.author,
      contents: a.contents,
      modified: a.modified,
      flags: a.flags,
      byDoxa: a.byDoxa,
    ),
    ShapeAnnotation a => ShapeAnnotation(
      id: id,
      pageIndex: pageIndex,
      kind: a.kind,
      rect: a.rect,
      width: a.width,
      fill: a.fill,
      lineStyle: a.lineStyle,
      color: a.color,
      opacity: a.opacity,
      author: a.author,
      contents: a.contents,
      modified: a.modified,
      flags: a.flags,
      byDoxa: a.byDoxa,
    ),
    StampAnnotation a => StampAnnotation(
      id: id,
      pageIndex: pageIndex,
      rect: a.rect,
      symbol: a.symbol,
      text: a.text,
      rotation: a.rotation,
      color: a.color,
      opacity: a.opacity,
      author: a.author,
      contents: a.contents,
      modified: a.modified,
      flags: a.flags,
      byDoxa: a.byDoxa,
    ),
    TextBoxAnnotation a => TextBoxAnnotation(
      id: id,
      pageIndex: pageIndex,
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
      author: a.author,
      modified: a.modified,
      flags: a.flags,
      byDoxa: a.byDoxa,
    ),
    OtherAnnotation a => OtherAnnotation(
      id: id,
      pageIndex: pageIndex,
      rect: a.rect,
      subtype: a.subtype,
      color: a.color,
      opacity: a.opacity,
      author: a.author,
      contents: a.contents,
      modified: a.modified,
      flags: a.flags,
      byDoxa: a.byDoxa,
    ),
  };
}

/// [id] of an annotation that goes from [fromPage] to [toPage]: only one
/// made from its place changes (see [onPage]).
String annotationIdOnPage(String id, int fromPage, int toPage) {
  if (fromPage == toPage) return id;
  final prefix = 'page$fromPage-annot';
  if (!id.startsWith(prefix)) return id;
  final index = id.substring(prefix.length);
  if (index.isEmpty || !index.codeUnits.every((c) => c >= 0x30 && c <= 0x39)) {
    return id;
  }
  return 'page$toPage-annot$index';
}

/// A highlight, underline, squiggly or strikeout (FR-MARK-001).
final class TextMarkup extends Annotation {
  /// A markup whose `/Rect` is the bounding box of [quads].
  TextMarkup({
    required super.id,
    required super.pageIndex,
    required this.kind,
    required this.quads,
    this.text,
    this.area = false,
    InkLineStyle lineStyle = InkLineStyle.solid,
    double lineWeight = defaultLineWeight,
    super.color,
    super.opacity,
    super.author,
    super.contents,
    super.modified,
    super.flags,
    super.byDoxa,
    PdfRect? rect,
  }) : assert(quads.isNotEmpty, 'A markup covers at least one quad'),
       lineStyle = kind.lineStyles.contains(lineStyle)
           ? lineStyle
           : InkLineStyle.solid,
       lineWeight = kind.supportsLineStyle
           ? normalizeLineWeight(lineWeight)
           : defaultLineWeight,
       super(rect: rect ?? boundsOfQuads(quads));

  final MarkupKind kind;

  /// `/QuadPoints`, one quad per line fragment.
  final List<PdfQuad> quads;

  /// The text the markup covers, for review and export (FR-MARK-010),
  /// kept in [DoxaMarker.textKey]. A note on the markup is [contents].
  final String? text;

  /// Whether this is an area highlight: one rectangle dragged over a
  /// figure or a scanned page, not over words (FR-MARK-009). It carries its
  /// own appearance (ADR-0016), with corners of [areaCornerRadius].
  final bool area;

  final InkLineStyle lineStyle;

  /// The thickness of an underline or squiggly, relative to its quad height.
  final double lineWeight;

  static const defaultLineWeight = 0.08;
  static const maxLineWeight = 0.25;

  static double normalizeLineWeight(double weight) =>
      weight.isFinite && weight > 0
      ? weight.clamp(0.01, maxLineWeight)
      : defaultLineWeight;

  /// The corner radius of an area highlight in PDF points, at most half
  /// its shorter side: about what a text highlight has on an ordinary
  /// line, and the same at any height (ADR-0017).
  static const areaCornerRadius = 2.5;

  @override
  String get subtype => kind.subtype;

  /// The bounding box of [quads], which may be rotated.
  static PdfRect boundsOfQuads(List<PdfQuad> quads) =>
      quads.map((q) => q.boundingRect).reduce((a, b) => a.union(b));

  TextMarkup copyWith({
    MarkupKind? kind,
    InkLineStyle? lineStyle,
    double? lineWeight,
    List<PdfQuad>? quads,
    String? text,
    int? color,
    double? opacity,
    String? author,
    String? contents,
    DateTime? modified,
    int? flags,
  }) => TextMarkup(
    id: id,
    pageIndex: pageIndex,
    kind: kind ?? this.kind,
    quads: quads ?? this.quads,
    // New quads mean a new /Rect; otherwise the current one is kept.
    rect: quads == null ? rect : null,
    text: text ?? this.text,
    area: area,
    lineStyle: lineStyle ?? this.lineStyle,
    lineWeight: lineWeight ?? this.lineWeight,
    color: color ?? this.color,
    opacity: opacity ?? this.opacity,
    author: author ?? this.author,
    contents: contents ?? this.contents,
    modified: modified ?? this.modified,
    flags: flags ?? this.flags,
    byDoxa: byDoxa,
  );

  @override
  bool operator ==(Object other) =>
      other is TextMarkup &&
      _sameBase(other) &&
      kind == other.kind &&
      text == other.text &&
      area == other.area &&
      lineStyle == other.lineStyle &&
      lineWeight == other.lineWeight &&
      _listEquals(quads, other.quads);

  @override
  int get hashCode => Object.hash(
    _baseHash,
    kind,
    text,
    area,
    lineStyle,
    lineWeight,
    Object.hashAll(quads),
  );
}

/// One stroke of an Ink annotation: its centreline and, when the stylus
/// reported it, the pressure at each point.
final class InkStroke {
  InkStroke(this.points, {this.pressures})
    : assert(points.isNotEmpty, 'A stroke has at least one point'),
      assert(
        pressures == null || pressures.length == points.length,
        'One pressure per point',
      );

  /// The centreline, as written to `/InkList`.
  final List<PdfPoint> points;

  /// From 0 to 1, one per point, after the user's sensitivity curve
  /// (FR-INK-002), so the width follows it directly (`strokeWidths` in
  /// `doxa_ink`); null without pressure.
  final List<double>? pressures;

  @override
  bool operator ==(Object other) =>
      other is InkStroke &&
      _listEquals(points, other.points) &&
      _nullableListEquals(pressures, other.pressures);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(points),
    pressures == null ? null : Object.hashAll(pressures!),
  );
}

/// The pattern drawn along an ink stroke.
enum InkLineStyle { solid, dashed, dotted }

/// A shape stored as one pressureless stroke (FR-NOTE-004, FR-NOTE-013).
enum InkShape {
  line,
  arrow,
  polygon,
  polyline;

  bool acceptsPoints(List<PdfPoint> points) => switch (this) {
    line || arrow => points.length == 2,
    polygon => points.length >= 3 && points.first != points.last,
    polyline => points.length >= 2,
  };
}

/// The shape at each decorated end of an arrow.
enum ArrowTip { filled, open, circle, bar }

/// The flat-ended shaft and clockwise head contours in PDF user space.
({
  PdfPoint shaftStart,
  PdfPoint shaftEnd,
  double dotWidth,
  List<List<PdfPoint>> contours,
})?
arrowGeometry(
  PdfPoint tail,
  PdfPoint tip,
  double width, {
  ArrowTip arrowTip = ArrowTip.filled,
  bool bothEnds = false,
}) {
  final dx = tip.x - tail.x, dy = tip.y - tail.y;
  final length = math.sqrt(dx * dx + dy * dy);
  if (length == 0 || !length.isFinite) return null;

  // Leave room for the shaft, even when there is a head at each end.
  // Open barbs need to be longer, or they close into a filled triangle.
  final open = arrowTip == ArrowTip.open;
  final headLength = math.min(
    open ? math.max(4.5 * width, 8.0) : math.max(3 * width, 6.0),
    length / (bothEnds ? 3 : 2),
  );
  final halfBase = math.max(headLength, width) / 2;
  final ux = dx / length, uy = dy / length;
  final halfWidth = width / 2;
  // Keep the opening visible on short arrows and leave room for the shaft
  // where it meets the inner corner.
  final barbBase = math.max(0.8 * headLength, halfWidth / 0.8);
  final slope = barbBase / headLength;
  final barbOffset = math.min(
    width * math.sqrt(1 + slope * slope),
    0.8 * barbBase,
  );
  final inset = switch (arrowTip) {
    ArrowTip.filled => headLength,
    ArrowTip.open => headLength * (barbOffset / barbBase),
    ArrowTip.circle => headLength / 2,
    ArrowTip.bar => math.min(halfWidth, headLength),
  };

  List<PdfPoint> head(PdfPoint end, double x, double y) {
    PdfPoint at(double back, double across) =>
        PdfPoint(end.x - x * back - y * across, end.y - y * back + x * across);

    switch (arrowTip) {
      case ArrowTip.filled:
        return [end, at(headLength, -halfBase), at(headLength, halfBase)];
      case ArrowTip.open:
        return [
          end,
          at(headLength, -barbBase),
          at(headLength, -barbBase + barbOffset),
          at(inset, 0),
          at(headLength, barbBase - barbOffset),
          at(headLength, barbBase),
        ];
      case ArrowTip.circle:
        const sides = 32;
        return [
          for (var i = 0; i < sides; i++)
            at(
              inset * math.cos(2 * math.pi * i / sides),
              inset * math.sin(2 * math.pi * i / sides),
            ),
        ];
      case ArrowTip.bar:
        return [
          at(-halfWidth, -halfBase),
          at(halfWidth, -halfBase),
          at(halfWidth, halfBase),
          at(-halfWidth, halfBase),
        ];
    }
  }

  final contours = [head(tip, ux, uy), if (bothEnds) head(tail, -ux, -uy)];
  final shaftEnd = PdfPoint(tip.x - ux * inset, tip.y - uy * inset);
  // Round dots must fit behind the tip, including on short arrows.
  final setback = math.sqrt(
    math.pow(tip.x - shaftEnd.x, 2) + math.pow(tip.y - shaftEnd.y, 2),
  );
  return (
    shaftStart: bothEnds
        ? PdfPoint(tail.x + ux * inset, tail.y + uy * inset)
        : tail,
    shaftEnd: shaftEnd,
    dotWidth: math.min(width, 2 * setback),
    contours: contours,
  );
}

/// Freehand ink or a shape stored as ink.
final class InkAnnotation extends Annotation {
  /// An ink annotation whose `/Rect` covers [strokes] and their width.
  InkAnnotation({
    required super.id,
    required super.pageIndex,
    required this.strokes,
    required this.width,
    this.tool = InkTool.pen,
    this.lineStyle = InkLineStyle.solid,
    this.shape,
    this.arrowTip = ArrowTip.filled,
    this.bothEnds = false,
    this.fill,
    super.color,
    super.opacity,
    super.author,
    super.contents,
    super.modified,
    super.flags,
    super.byDoxa,
    PdfRect? rect,
  }) : assert(strokes.isNotEmpty, 'Ink has at least one stroke'),
       assert(width > 0, 'Ink has a positive width'),
       assert(
         shape == null ||
             (strokes.length == 1 &&
                 shape.acceptsPoints(strokes.single.points) &&
                 strokes.single.pressures == null),
         'An ink shape has one stroke with valid points and no pressure',
       ),
       assert(
         fill == null ||
             (shape == InkShape.polygon && fill >= 0 && fill <= 0xFFFFFF),
       ),
       assert(
         shape == InkShape.arrow || (arrowTip == ArrowTip.filled && !bothEnds),
       ),
       super(
         rect:
             rect ??
             boundsOfStrokes(
               strokes,
               width,
               shape: shape,
               arrowTip: arrowTip,
               bothEnds: bothEnds,
             ),
       );

  final List<InkStroke> strokes;

  /// The border width (`/Border`, which PDFium reads and writes): the
  /// width at full pressure, in points.
  final double width;
  final InkTool tool;
  final InkLineStyle lineStyle;

  /// The shape drawn through the points, or null for freehand ink.
  final InkShape? shape;
  final ArrowTip arrowTip;
  final bool bothEnds;

  /// The polygon interior colour (0xRRGGBB), or null for no fill.
  final int? fill;

  @override
  String get subtype => 'Ink';

  /// The box around every point, grown by half of [width] so that the
  /// outline fits. An arrow also includes every head contour.
  static PdfRect boundsOfStrokes(
    List<InkStroke> strokes,
    double width, {
    InkShape? shape,
    ArrowTip arrowTip = ArrowTip.filled,
    bool bothEnds = false,
  }) {
    var left = double.infinity, bottom = double.infinity;
    var right = double.negativeInfinity, top = double.negativeInfinity;
    void include(PdfPoint p) {
      left = math.min(left, p.x);
      bottom = math.min(bottom, p.y);
      right = math.max(right, p.x);
      top = math.max(top, p.y);
    }

    for (final stroke in strokes) {
      stroke.points.forEach(include);
    }
    if (shape == InkShape.arrow) {
      final points = strokes.single.points;
      final arrow = arrowGeometry(
        points.first,
        points.last,
        width,
        arrowTip: arrowTip,
        bothEnds: bothEnds,
      );
      if (arrow != null) {
        for (final contour in arrow.contours) {
          contour.forEach(include);
        }
      }
    }
    return PdfRect(left, bottom, right, top).inflate(width / 2);
  }

  InkAnnotation copyWith({
    List<InkStroke>? strokes,
    double? width,
    InkTool? tool,
    InkLineStyle? lineStyle,
    InkShape? Function()? shape,
    ArrowTip? arrowTip,
    bool? bothEnds,
    int? Function()? fill,
    int? color,
    double? opacity,
    String? author,
    String? contents,
    DateTime? modified,
    int? flags,
  }) => InkAnnotation(
    id: id,
    pageIndex: pageIndex,
    strokes: strokes ?? this.strokes,
    width: width ?? this.width,
    // New geometry means a new /Rect; otherwise the current one is kept.
    rect:
        strokes == null &&
            width == null &&
            shape == null &&
            arrowTip == null &&
            bothEnds == null
        ? rect
        : null,
    shape: shape == null ? this.shape : shape(),
    arrowTip: arrowTip ?? this.arrowTip,
    bothEnds: bothEnds ?? this.bothEnds,
    fill: fill == null ? this.fill : fill(),
    tool: tool ?? this.tool,
    lineStyle: lineStyle ?? this.lineStyle,
    color: color ?? this.color,
    opacity: opacity ?? this.opacity,
    author: author ?? this.author,
    contents: contents ?? this.contents,
    modified: modified ?? this.modified,
    flags: flags ?? this.flags,
    byDoxa: byDoxa,
  );

  @override
  bool operator ==(Object other) =>
      other is InkAnnotation &&
      _sameBase(other) &&
      width == other.width &&
      tool == other.tool &&
      lineStyle == other.lineStyle &&
      shape == other.shape &&
      arrowTip == other.arrowTip &&
      bothEnds == other.bothEnds &&
      fill == other.fill &&
      _listEquals(strokes, other.strokes);

  @override
  int get hashCode => Object.hash(
    _baseHash,
    width,
    tool,
    lineStyle,
    shape,
    arrowTip,
    bothEnds,
    fill,
    Object.hashAll(strokes),
  );
}

/// A sticky note (`/Text`, FR-NOTE-001): an icon whose top-left corner is
/// [at], drawn the same size at every zoom ([Annotation.noZoomFlag]), with
/// the note in [contents].
///
/// Doxa reads only its own notes as [TextNote]; other apps' notes stay
/// [OtherAnnotation], whose keys and appearance Doxa keeps.
final class TextNote extends Annotation {
  TextNote({
    required super.id,
    required super.pageIndex,
    required PdfPoint at,
    super.color,
    super.opacity,
    super.author,
    super.contents,
    super.modified,
    super.flags = defaultFlags,
    super.byDoxa,
  }) : super(rect: PdfRect(at.x, at.y - iconSize, at.x + iconSize, at.y));

  /// A note whose `/Rect` is [rect] as read from a file.
  TextNote.fromRect({
    required super.id,
    required super.pageIndex,
    required super.rect,
    super.color,
    super.opacity,
    super.author,
    super.contents,
    super.modified,
    super.flags = defaultFlags,
    super.byDoxa,
  });

  /// The side of the icon, in points at 100 %.
  static const iconSize = 20.0;

  /// Printed, and drawn upright at the same size on screen.
  static const defaultFlags =
      Annotation.printFlag | Annotation.noZoomFlag | Annotation.noRotateFlag;

  /// The icon's top-left corner.
  PdfPoint get at {
    final r = rect.normalized();
    return PdfPoint(r.left, r.top);
  }

  @override
  String get subtype => 'Text';

  /// A copy with the given fields changed. The `/Rect` changes only with
  /// [at]: a note read from a file keeps its own (#316).
  TextNote copyWith({
    PdfPoint? at,
    int? color,
    double? opacity,
    String? author,
    String? contents,
    DateTime? modified,
    int? flags,
  }) => TextNote.fromRect(
    id: id,
    pageIndex: pageIndex,
    rect: at == null
        ? rect
        : PdfRect(at.x, at.y - iconSize, at.x + iconSize, at.y),
    color: color ?? this.color,
    opacity: opacity ?? this.opacity,
    author: author ?? this.author,
    contents: contents ?? this.contents,
    modified: modified ?? this.modified,
    flags: flags ?? this.flags,
    byDoxa: byDoxa,
  );

  @override
  bool operator ==(Object other) => other is TextNote && _sameBase(other);

  @override
  int get hashCode => Object.hash(_baseHash, subtype);
}

/// The closed shapes Doxa draws as their own PDF subtype (FR-NOTE-004).
/// Lines and arrows are written otherwise: PDFium cannot create `/Line`.
enum ShapeKind {
  rectangle('Square'),
  ellipse('Circle');

  const ShapeKind(this.subtype);

  /// The PDF `/Subtype` name, without the slash.
  final String subtype;

  static ShapeKind? fromSubtype(String subtype) {
    for (final kind in values) {
      if (kind.subtype == subtype) return kind;
    }
    return null;
  }
}

/// A rectangle or an ellipse inscribed in [rect] (`/Square`, `/Circle`,
/// FR-NOTE-004): outlined in [color] with [width] points and [lineStyle],
/// and filled with [fill] (0xRRGGBB, `/IC`) when it is not null.
///
/// Doxa reads only its own shapes as [ShapeAnnotation]; other apps' stay
/// [OtherAnnotation].
final class ShapeAnnotation extends Annotation {
  ShapeAnnotation({
    required super.id,
    required super.pageIndex,
    required this.kind,
    required super.rect,
    required this.width,
    this.fill,
    this.lineStyle = InkLineStyle.solid,
    super.color,
    super.opacity,
    super.author,
    super.contents,
    super.modified,
    super.flags,
    super.byDoxa,
  }) : assert(width > 0, 'A shape has a positive width');

  final ShapeKind kind;

  /// The outline width (`/BS /W`), in points.
  final double width;

  /// The interior colour (`/IC`) as 0xRRGGBB, or null for no fill.
  final int? fill;
  final InkLineStyle lineStyle;

  @override
  String get subtype => kind.subtype;

  ShapeAnnotation copyWith({
    ShapeKind? kind,
    PdfRect? rect,
    double? width,
    int? Function()? fill,
    InkLineStyle? lineStyle,
    int? color,
    double? opacity,
    String? author,
    String? contents,
    DateTime? modified,
    int? flags,
  }) => ShapeAnnotation(
    id: id,
    pageIndex: pageIndex,
    kind: kind ?? this.kind,
    rect: rect ?? this.rect,
    width: width ?? this.width,
    fill: fill == null ? this.fill : fill(),
    lineStyle: lineStyle ?? this.lineStyle,
    color: color ?? this.color,
    opacity: opacity ?? this.opacity,
    author: author ?? this.author,
    contents: contents ?? this.contents,
    modified: modified ?? this.modified,
    flags: flags ?? this.flags,
    byDoxa: byDoxa,
  );

  @override
  bool operator ==(Object other) =>
      other is ShapeAnnotation &&
      _sameBase(other) &&
      kind == other.kind &&
      width == other.width &&
      fill == other.fill &&
      lineStyle == other.lineStyle;

  @override
  int get hashCode => Object.hash(_baseHash, kind, width, fill, lineStyle);
}

/// The symbols Doxa's stamps can show (FR-NOTE-006). Each is drawn as a
/// vector path in the stamp's colour, so no font is needed.
enum StampSymbol {
  check('✓'),
  cross('✗'),
  question('?'),
  exclamation('!');

  const StampSymbol(this.character);

  /// The character that names this symbol in the review list and export.
  final String character;
}

/// A stamp (`/Stamp`, FR-NOTE-006): a symbol or a short text inside [rect],
/// in [color] and [opacity]. Doxa draws its own appearance (ADR-0020 §2).
///
/// Exactly one of [symbol] and [text] is set. Doxa reads only its own stamps
/// as [StampAnnotation]; other apps' stay [OtherAnnotation].
final class StampAnnotation extends Annotation {
  StampAnnotation({
    required super.id,
    required super.pageIndex,
    required super.rect,
    this.symbol,
    String? text,
    this.rotation = 0,
    super.color,
    super.opacity,
    super.author,
    super.contents,
    super.modified,
    super.flags,
    super.byDoxa,
  }) : assert(
         (symbol == null) != (text == null),
         'A stamp has exactly one of a symbol and a text',
       ),
       assert(
         text == null || text.trim().isNotEmpty,
         'A stamp text is not blank',
       ),
       assert(rotation >= 0 && rotation <= 3, 'Quarter turns'),
       text = text?.trim();

  /// The symbol drawn in the stamp, or null for a text stamp.
  final StampSymbol? symbol;

  /// The text of a text stamp, trimmed, or null for a symbol stamp.
  final String? text;

  /// Counterclockwise quarter turns in PDF user space, so a stamp stands
  /// upright on a page shown rotated.
  final int rotation;

  /// Where the stamp is drawn before [rotation] turns it around the centre
  /// of [rect]: its sides swap for an odd number of turns.
  PdfRect get uprightRect {
    final r = rect.normalized();
    if (rotation.isEven) return r;
    final cx = (r.left + r.right) / 2, cy = (r.bottom + r.top) / 2;
    return PdfRect(
      cx - r.height / 2,
      cy - r.width / 2,
      cx + r.height / 2,
      cy + r.width / 2,
    );
  }

  @override
  String get subtype => 'Stamp';

  /// The [DoxaMarker.stampKey] value: `symbol:<name>` or `text:<the text>`.
  String get stampMarker => symbol != null
      ? '${DoxaMarker.stampSymbolPrefix}${symbol!.name}'
      : '${DoxaMarker.stampTextPrefix}$text';

  /// The symbol or text [marker] encodes, or null where it is not a valid
  /// [DoxaMarker.stampKey] value.
  static ({StampSymbol? symbol, String? text})? decodeMarker(String marker) {
    if (marker.startsWith(DoxaMarker.stampSymbolPrefix)) {
      final symbol = StampSymbol.values
          .asNameMap()[marker.substring(DoxaMarker.stampSymbolPrefix.length)];
      return symbol == null ? null : (symbol: symbol, text: null);
    }
    if (marker.startsWith(DoxaMarker.stampTextPrefix)) {
      final text = marker.substring(DoxaMarker.stampTextPrefix.length).trim();
      return text.isEmpty ? null : (symbol: null, text: text);
    }
    return null;
  }

  StampAnnotation copyWith({
    PdfRect? rect,
    int? color,
    double? opacity,
    String? author,
    String? contents,
    DateTime? modified,
    int? flags,
  }) => StampAnnotation(
    id: id,
    pageIndex: pageIndex,
    rect: rect ?? this.rect,
    symbol: symbol,
    text: text,
    rotation: rotation,
    color: color ?? this.color,
    opacity: opacity ?? this.opacity,
    author: author ?? this.author,
    contents: contents ?? this.contents,
    modified: modified ?? this.modified,
    flags: flags ?? this.flags,
    byDoxa: byDoxa,
  );

  @override
  bool operator ==(Object other) =>
      other is StampAnnotation &&
      _sameBase(other) &&
      symbol == other.symbol &&
      text == other.text &&
      rotation == other.rotation;

  @override
  int get hashCode => Object.hash(_baseHash, symbol, text, rotation);
}

/// A FreeText annotation whose appearance is drawn from font outlines.
final class TextBoxAnnotation extends Annotation {
  TextBoxAnnotation({
    required super.id,
    required super.pageIndex,
    required super.rect,
    required this.text,
    required this.fontFamily,
    required this.fontSize,
    this.backgroundColor,
    this.boxWidth,
    this.rotation = 0,
    Iterable<String> fallbackFonts = const [],
    super.color = 0,
    super.opacity,
    super.author,
    super.modified,
    super.flags,
    super.byDoxa = true,
  }) : fallbackFonts = List.unmodifiable(fallbackFonts);

  final String text;
  final String fontFamily;
  final double fontSize;
  final int? backgroundColor;

  /// The chosen outer width in points, or null for natural width.
  final double? boxWidth;

  /// Counterclockwise quarter turns in PDF user space.
  final int rotation;
  final List<String> fallbackFonts;

  Iterable<String> get fontOrder => [fontFamily, ...fallbackFonts];

  @override
  String get subtype => 'FreeText';

  TextBoxAnnotation copyWith({
    PdfRect? rect,
    String? text,
    String? fontFamily,
    double? fontSize,
    int? color,
    double? opacity,
    int? backgroundColor,
    bool clearBackground = false,
    double? boxWidth,
    bool clearWidth = false,
    int? rotation,
    Iterable<String>? fallbackFonts,
    int? flags,
    DateTime? modified,
  }) => TextBoxAnnotation(
    id: id,
    pageIndex: pageIndex,
    rect: rect ?? this.rect,
    text: text ?? this.text,
    fontFamily: fontFamily ?? this.fontFamily,
    fontSize: fontSize ?? this.fontSize,
    color: color ?? this.color,
    opacity: opacity ?? this.opacity,
    backgroundColor: clearBackground
        ? null
        : backgroundColor ?? this.backgroundColor,
    boxWidth: clearWidth ? null : boxWidth ?? this.boxWidth,
    rotation: rotation ?? this.rotation,
    fallbackFonts: fallbackFonts ?? this.fallbackFonts,
    author: author,
    modified: modified ?? this.modified,
    flags: flags ?? this.flags,
    byDoxa: byDoxa,
  );

  /// Whether the same appearance can be used at another position.
  bool sameAppearance(TextBoxAnnotation other) =>
      text == other.text &&
      fontFamily == other.fontFamily &&
      fontSize == other.fontSize &&
      backgroundColor == other.backgroundColor &&
      boxWidth == other.boxWidth &&
      rotation == other.rotation &&
      color == other.color &&
      opacity == other.opacity &&
      _listEquals(fallbackFonts, other.fallbackFonts);

  @override
  bool operator ==(Object other) =>
      other is TextBoxAnnotation && _sameBase(other) && sameAppearance(other);

  @override
  int get hashCode => Object.hash(
    _baseHash,
    text,
    fontFamily,
    fontSize,
    backgroundColor,
    boxWidth,
    rotation,
    Object.hashAll(fallbackFonts),
  );
}

/// The extra characters of WinAnsi encoding outside Latin-1, the ones
/// Helvetica-Bold can write: € ‚ ƒ „ … † ‡ ˆ ‰ Š ‹ Œ Ž ‘ ’ “ ” • – — ˜ ™
/// š › œ ž Ÿ.
const _winAnsiExtras = {
  0x20AC,
  0x201A,
  0x0192,
  0x201E,
  0x2026,
  0x2020,
  0x2021,
  0x02C6,
  0x2030,
  0x0160,
  0x2039,
  0x0152,
  0x017D,
  0x2018,
  0x2019,
  0x201C,
  0x201D,
  0x2022,
  0x2013,
  0x2014,
  0x02DC,
  0x2122,
  0x0161,
  0x203A,
  0x0153,
  0x017E,
  0x0178,
};

/// Whether every character of [text] can be written in Helvetica-Bold's
/// standard encoding (WinAnsi): ASCII, Latin-1 and its extra characters.
/// Portuguese always fits (FR-NOTE-006); Cyrillic, Greek and CJK do not.
bool stampTextFitsStandardFont(String text) => text.runes.every(
  (rune) =>
      (rune >= 0x20 && rune <= 0x7E) ||
      (rune >= 0xA0 && rune <= 0xFF) ||
      _winAnsiExtras.contains(rune),
);

/// Any other annotation (notes, links, shapes, stamps, form widgets…),
/// kept so it can be listed and its colour or contents edited. Doxa never
/// rebuilds it.
final class OtherAnnotation extends Annotation {
  const OtherAnnotation({
    required super.id,
    required super.pageIndex,
    required super.rect,
    required this.subtype,
    super.color,
    super.opacity,
    super.author,
    super.contents,
    super.modified,
    super.flags,
    super.byDoxa,
  });

  @override
  final String subtype;

  OtherAnnotation copyWith({
    int? color,
    double? opacity,
    String? author,
    String? contents,
    DateTime? modified,
    int? flags,
  }) => OtherAnnotation(
    id: id,
    pageIndex: pageIndex,
    rect: rect,
    subtype: subtype,
    color: color ?? this.color,
    opacity: opacity ?? this.opacity,
    author: author ?? this.author,
    contents: contents ?? this.contents,
    modified: modified ?? this.modified,
    flags: flags ?? this.flags,
    byDoxa: byDoxa,
  );

  @override
  bool operator ==(Object other) =>
      other is OtherAnnotation && _sameBase(other) && subtype == other.subtype;

  @override
  int get hashCode => Object.hash(_baseHash, subtype);
}

/// The `/DoxaPressure` text of an Ink annotation: each pressure quantised
/// to one of [levels] steps and written as one character of the base64url
/// alphabet, with a comma between strokes. A text string is used because
/// PDFium writes no arrays into annotation dictionaries
/// (`docs/plan/04-pdf-engine.md`).
abstract final class PressureCodec {
  static const _alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

  /// The number of pressure steps; a decoded value is within half a step
  /// (1 / 126) of the original.
  static const levels = 64;

  static String encode(List<List<double>> strokes) => [
    for (final stroke in strokes)
      String.fromCharCodes([
        for (final p in stroke)
          _alphabet.codeUnitAt((p.clamp(0.0, 1.0) * (levels - 1)).round()),
      ]),
  ].join(',');

  /// The pressures per stroke, or null where [text] is not a valid
  /// encoding (another writer, or a damaged file).
  static List<List<double>>? decode(String text) {
    final strokes = <List<double>>[];
    for (final part in text.split(',')) {
      final stroke = <double>[];
      for (final unit in part.codeUnits) {
        final level = _alphabet.indexOf(String.fromCharCode(unit));
        if (level < 0) return null;
        stroke.add(level / (levels - 1));
      }
      strokes.add(stroke);
    }
    return strokes;
  }
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _nullableListEquals<T>(List<T>? a, List<T>? b) =>
    a == null || b == null ? a == b : _listEquals(a, b);
