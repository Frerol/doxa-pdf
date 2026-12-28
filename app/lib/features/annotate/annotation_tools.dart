// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_ink/doxa_ink.dart';
import 'package:material_ui/material_ui.dart';

import 'text_box_fonts.dart';

/// The annotation tools in toolbar order (docs/plan/05-ux-design.md §7,
/// "Annotation toolbar"). Every markup type is its own tool.
enum AnnotationTool {
  smartHighlighter(ToolKind.markup),
  underline(ToolKind.markup),
  strikeout(ToolKind.markup),
  squiggly(ToolKind.markup),
  pen(ToolKind.pen),
  highlighterPen(ToolKind.pen),
  shape(ToolKind.shape),
  eraser(ToolKind.eraser),
  // The pen selects with a tap (#280).
  select(ToolKind.lasso),
  lasso(ToolKind.lasso),
  note(ToolKind.note),
  textBox(ToolKind.textBox),
  stamp(ToolKind.stamp);

  const AnnotationTool(this.kind);
  final ToolKind kind;

  /// Whether the tool leaves wide, translucent marks: its strokes are drawn
  /// with Multiply so the text under them stays readable (FR-INK-004).
  bool get highlights => this == smartHighlighter || this == highlighterPen;

  /// Whether the tool can leave an ink stroke, so it has a width.
  bool get hasWidth =>
      kind == ToolKind.pen ||
      kind == ToolKind.shape ||
      kind == ToolKind.eraser ||
      this == smartHighlighter;

  bool get hasColour => kind != ToolKind.eraser && kind != ToolKind.lasso;

  /// The lasso and the select tool select what is already there; they
  /// have nothing to preset.
  bool get hasPresets => kind != ToolKind.lasso;

  /// The width range of the style panel's slider, in PDF points.
  ({double min, double max}) get widthRange => switch (this) {
    smartHighlighter || highlighterPen => (min: 4, max: 40),
    eraser => (min: 4, max: 80),
    _ => (min: 0.25, max: 20),
  };
}

enum ToolKind { markup, pen, shape, eraser, lasso, note, textBox, stamp }

/// The shapes the shape tool draws (FR-NOTE-004), each with a preset of its
/// own. The order is that of the saved presets: new shapes go at the end.
enum ShapeChoice {
  line,
  arrow.tipped(ArrowTip.filled),
  rectangle,
  ellipse,
  // Ink in the PDF, not shapes of their own (FR-NOTE-013, ADR-0021).
  diamond(PolygonKind.diamond),
  trapezium(PolygonKind.trapezium),
  pentagon(PolygonKind.pentagon),
  hexagon(PolygonKind.hexagon),
  heptagon(PolygonKind.heptagon),
  octagon(PolygonKind.octagon),
  cloud(PolygonKind.cloud),
  polyline,
  triangle(PolygonKind.triangle),
  // Tips and two-headed arrows (FR-NOTE-014, ADR-0022).
  arrowOpen.tipped(ArrowTip.open),
  arrowCircle.tipped(ArrowTip.circle),
  arrowBar.tipped(ArrowTip.bar),
  arrowBoth.tipped(ArrowTip.filled, bothEnds: true),
  arrowOpenBoth.tipped(ArrowTip.open, bothEnds: true),
  arrowCircleBoth.tipped(ArrowTip.circle, bothEnds: true),
  arrowBarBoth.tipped(ArrowTip.bar, bothEnds: true);

  const ShapeChoice([this.polygon]) : arrowTip = null, bothEnds = false;
  const ShapeChoice.tipped(ArrowTip this.arrowTip, {this.bothEnds = false})
    : polygon = null;

  /// The tip of an arrow, null for any other shape, and whether both of its
  /// ends have one.
  final ArrowTip? arrowTip;
  final bool bothEnds;

  /// The corners it has, or null when it is not a polygon.
  final PolygonKind? polygon;

  /// The shapes with a button of their own, in order.
  static const direct = [line, polyline, rectangle, ellipse, cloud];

  /// The shapes in the arrow menu.
  static const arrows = [
    arrow,
    arrowOpen,
    arrowCircle,
    arrowBar,
    arrowBoth,
    arrowOpenBoth,
    arrowCircleBoth,
    arrowBarBoth,
  ];

  /// The shapes in the polygon menu, by number of sides.
  static const polygons = [
    triangle,
    diamond,
    trapezium,
    pentagon,
    hexagon,
    heptagon,
    octagon,
  ];

  /// Whether the shape is closed, or can be, and so takes a fill.
  bool get closed => this != line && arrowTip == null;
}

/// Whether the eraser removes the entire ink annotation or cuts its strokes.
enum EraserMode { stroke, partial }

/// How much a pen stroke is smoothed: the optional arc-length smoothing
/// of ADR-0006, with its radius in screen pixels.
enum Stabilisation {
  off(0),
  low(2),
  high(4);

  const Stabilisation(this.radius);
  final double radius;
}

/// Where the tool row is docked (§7, "Annotation toolbar").
enum ToolbarEdge {
  top,
  bottom,
  left,
  right;

  bool get vertical => this == left || this == right;
}

/// One of a tool's presets (FR-INK-009): four, or one for each shape. Keys this version does not
/// know, written by a newer one, are kept so saving never drops them.
@immutable
final class ToolPreset {
  const ToolPreset({
    required this.colour,
    this.width = 1.5,
    this.opacity = 1,
    this.pressure = true,
    this.nib = PenNib.ballpoint,
    this.lineStyle = InkLineStyle.solid,
    this.lineWeight = TextMarkup.defaultLineWeight,
    this.straightLine = false,
    this.recognizeShapes = true,
    this.stabilisation = Stabilisation.off,
    this.eraserMode = EraserMode.partial,
    this.inkOnly = true,
    this.area = false,
    this.stamp = StampChoice.check,
    this.shape = ShapeChoice.line,
    this.fill,
    this.font = _defaultFont,
    this.fontSize = 14,
    this.extra = const {},
  });

  /// Opaque ARGB; [opacity] carries the transparency.
  final int colour;

  /// Stroke width in PDF points, for tools with [AnnotationTool.hasWidth].
  final double width;

  /// From 0.1 to 1.
  final double opacity;

  /// Whether the width follows the stylus pressure (FR-INK-002).
  final bool pressure;

  /// The pen type: how the width follows the pressure (pens only).
  final PenNib nib;

  /// Solid, dashed or dotted, for pens, underline and squiggly.
  final InkLineStyle lineStyle;

  /// The thickness of an underline or squiggly relative to the text line.
  final double lineWeight;

  /// Whether a stroke becomes a straight line from where it started to
  /// where it ended (pens; FR-INK-004 for the highlighter pen).
  final bool straightLine;

  /// Whether holding the pen still at the end of a stroke turns it into a
  /// shape (FR-INK-010; the pen only).
  final bool recognizeShapes;
  final Stabilisation stabilisation;
  final EraserMode eraserMode;

  /// Whether the eraser leaves text markup in place.
  final bool inkOnly;

  /// Whether the text highlighter draws a rectangle instead of marking
  /// words: an area highlight, for figures and scanned pages (FR-MARK-009).
  final bool area;

  /// What the stamp tool places, as a [StampChoice] key (FR-NOTE-006).
  final String stamp;

  /// Which shape the shape tool draws (FR-NOTE-004).
  final ShapeChoice shape;

  /// The fill of a closed shape, or the background of a text box, as opaque
  /// ARGB; null for none.
  final int? fill;

  /// The font family of a text box (FR-NOTE-007), and its size in points.
  final String font;
  final double fontSize;

  static const _defaultFont = 'Manrope Text';
  static const minFontSize = 4.0, maxFontSize = 144.0;
  final Map<String, Object?> extra;

  static const _known = {
    'colour',
    'width',
    'opacity',
    'pressure',
    'nib',
    'lineStyle',
    'lineWeight',
    'straightLine',
    'recognizeShapes',
    'stabilisation',
    'eraserMode',
    'inkOnly',
    'area',
    'stamp',
    'shape',
    'fill',
    'font',
    'fontSize',
  };

  Color get color => Color(colour);

  ToolPreset copyWith({
    int? colour,
    double? width,
    double? opacity,
    bool? pressure,
    PenNib? nib,
    InkLineStyle? lineStyle,
    double? lineWeight,
    bool? straightLine,
    bool? recognizeShapes,
    Stabilisation? stabilisation,
    EraserMode? eraserMode,
    bool? inkOnly,
    bool? area,
    String? stamp,
    ShapeChoice? shape,
    int? Function()? fill,
    String? font,
    double? fontSize,
  }) => ToolPreset(
    colour: colour ?? this.colour,
    width: width ?? this.width,
    opacity: opacity ?? this.opacity,
    pressure: pressure ?? this.pressure,
    nib: nib ?? this.nib,
    lineStyle: lineStyle ?? this.lineStyle,
    lineWeight: lineWeight ?? this.lineWeight,
    straightLine: straightLine ?? this.straightLine,
    recognizeShapes: recognizeShapes ?? this.recognizeShapes,
    stabilisation: stabilisation ?? this.stabilisation,
    eraserMode: eraserMode ?? this.eraserMode,
    inkOnly: inkOnly ?? this.inkOnly,
    area: area ?? this.area,
    stamp: stamp ?? this.stamp,
    shape: shape ?? this.shape,
    fill: fill == null ? this.fill : fill(),
    font: font ?? this.font,
    fontSize: fontSize ?? this.fontSize,
    extra: extra,
  );

  Map<String, Object?> toJson() => {
    ...extra,
    'colour': colour,
    'width': width,
    'opacity': opacity,
    'pressure': pressure,
    'nib': nib.name,
    'lineStyle': lineStyle.name,
    'lineWeight': lineWeight,
    'straightLine': straightLine,
    'recognizeShapes': recognizeShapes,
    'stabilisation': stabilisation.name,
    'eraserMode': eraserMode.name,
    'inkOnly': inkOnly,
    'area': area,
    'stamp': stamp,
    'shape': shape.name,
    'fill': fill,
    'font': font,
    'fontSize': fontSize,
  };

  /// Broken values fall back to [fallback]'s, so a damaged row never hides
  /// a tool.
  factory ToolPreset.fromJson(
    Map<String, Object?> json, {
    required ToolPreset fallback,
  }) {
    final colour = json['colour'];
    final width = json['width'];
    final lineWeight = json['lineWeight'];
    final opacity = json['opacity'];
    final pressure = json['pressure'];
    final straightLine = json['straightLine'];
    final recognizeShapes = json['recognizeShapes'];
    final inkOnly = json['inkOnly'];
    final area = json['area'];
    final stamp = json['stamp'];
    final rawFill = json['fill'];
    final font = json['font'];
    final fontSize = json['fontSize'];
    final int? fill;
    if (!json.containsKey('fill') || rawFill == null) {
      fill = null;
    } else if (rawFill is int && rawFill >= 0 && rawFill <= 0xffffffff) {
      fill = rawFill | 0xff000000;
    } else {
      fill = fallback.fill;
    }
    return ToolPreset(
      colour: colour is int && colour >= 0 && colour <= 0xffffffff
          ? colour | 0xff000000
          : fallback.colour,
      width: width is num && width.isFinite && width > 0
          ? width.toDouble()
          : fallback.width,
      opacity: opacity is num && opacity >= 0.1 && opacity <= 1
          ? opacity.toDouble()
          : fallback.opacity,
      pressure: pressure is bool ? pressure : fallback.pressure,
      nib: _named(PenNib.values, json['nib']) ?? fallback.nib,
      lineStyle:
          _named(InkLineStyle.values, json['lineStyle']) ?? fallback.lineStyle,
      lineWeight: lineWeight is num && lineWeight.isFinite && lineWeight > 0
          ? TextMarkup.normalizeLineWeight(lineWeight.toDouble())
          : fallback.lineWeight,
      straightLine: straightLine is bool ? straightLine : fallback.straightLine,
      recognizeShapes: recognizeShapes is bool
          ? recognizeShapes
          : fallback.recognizeShapes,
      stabilisation:
          _named(Stabilisation.values, json['stabilisation']) ??
          fallback.stabilisation,
      eraserMode:
          _named(EraserMode.values, json['eraserMode']) ?? fallback.eraserMode,
      inkOnly: inkOnly is bool ? inkOnly : fallback.inkOnly,
      area: area is bool ? area : fallback.area,
      stamp: stamp is String && StampChoice.isValid(stamp)
          ? stamp
          : fallback.stamp,
      shape: _named(ShapeChoice.values, json['shape']) ?? fallback.shape,
      fill: fill,
      font: font is String && font.trim().isNotEmpty ? font : fallback.font,
      fontSize:
          fontSize is num && fontSize >= minFontSize && fontSize <= maxFontSize
          ? fontSize.toDouble()
          : fallback.fontSize,
      extra: {
        for (final entry in json.entries)
          if (!_known.contains(entry.key)) entry.key: entry.value,
      },
    );
  }

  static T? _named<T extends Enum>(List<T> values, Object? name) =>
      name is String ? values.asNameMap()[name] : null;

  @override
  bool operator ==(Object other) =>
      other is ToolPreset &&
      colour == other.colour &&
      width == other.width &&
      opacity == other.opacity &&
      pressure == other.pressure &&
      nib == other.nib &&
      lineStyle == other.lineStyle &&
      lineWeight == other.lineWeight &&
      straightLine == other.straightLine &&
      recognizeShapes == other.recognizeShapes &&
      stabilisation == other.stabilisation &&
      eraserMode == other.eraserMode &&
      inkOnly == other.inkOnly &&
      area == other.area &&
      stamp == other.stamp &&
      shape == other.shape &&
      fill == other.fill &&
      font == other.font &&
      fontSize == other.fontSize &&
      _sameExtra(extra, other.extra);

  static bool _sameExtra(Map<String, Object?> a, Map<String, Object?> b) =>
      a.length == b.length && jsonEncode(a) == jsonEncode(b);

  @override
  int get hashCode => Object.hash(
    colour,
    width,
    opacity,
    pressure,
    nib,
    lineStyle,
    lineWeight,
    straightLine,
    recognizeShapes,
    stabilisation,
    eraserMode,
    inkOnly,
    area,
    stamp,
    shape,
    fill,
    font,
    fontSize,
  );
}

const presetsPerTool = 4;

// The first study palette colours (FR-MARK-002) for highlights, so the
// tools and the swatches share one yellow (#227), and darker colours that
// read as lines and handwriting.
final _highlights = [
  for (final colour in StudyPalette.defaults().colors.take(presetsPerTool))
    colour.argb,
];
const _lines = [0xFFE03131, 0xFF1971C2, 0xFF2F9E44, 0xFF212529];
// Blue first: the pen's default ink (maintainer decision 2026-12-08).
const _inks = [0xFF1971C2, 0xFF212529, 0xFFE03131, 0xFF2F9E44];

/// The presets a tool starts with.
List<ToolPreset> defaultPresets(AnnotationTool tool) => switch (tool) {
  AnnotationTool.smartHighlighter || AnnotationTool.highlighterPen => [
    for (final colour in _highlights)
      ToolPreset(colour: colour, width: 12, pressure: false),
  ],
  AnnotationTool.underline ||
  AnnotationTool.strikeout ||
  AnnotationTool.squiggly => [
    for (final colour in _lines) ToolPreset(colour: colour),
  ],
  AnnotationTool.pen => [
    for (final colour in _inks) ToolPreset(colour: colour),
  ],
  AnnotationTool.eraser => [
    for (final width in const [6.0, 12.0, 24.0, 48.0])
      ToolPreset(colour: 0xFF000000, width: width, pressure: false),
  ],
  AnnotationTool.note => [
    for (final colour in _highlights) ToolPreset(colour: colour),
  ],
  // Text is read: dark first, unlike the pen.
  AnnotationTool.textBox => [
    for (final colour in const [0xFF212529, 0xFF1971C2, 0xFFE03131, 0xFF2F9E44])
      ToolPreset(colour: colour),
  ],
  // ✓ green, ✗ red, ? blue, ! orange (maintainer decision 2026-12-16).
  AnnotationTool.stamp => [
    for (final choice in [
      StampChoice.check,
      StampChoice.cross,
      StampChoice.question,
      StampChoice.exclamation,
    ])
      ToolPreset(colour: StampChoice.defaultColour(choice), stamp: choice),
  ],
  // One for each shape, in the shape tool's blue, no fill.
  AnnotationTool.shape => [
    for (final choice in ShapeChoice.values)
      ToolPreset(colour: 0xFF1971C2, shape: choice),
  ],
  AnnotationTool.select || AnnotationTool.lasso => const [],
};

/// The stamps the stamp tool can place, by key (FR-NOTE-006): a symbol,
/// a built-in text shown in the app's language, or the user's own text
/// (`text:` and the text, #346).
abstract final class StampChoice {
  static const check = 'symbol:check';
  static const cross = 'symbol:cross';
  static const question = 'symbol:question';
  static const exclamation = 'symbol:exclamation';
  static const important = 'builtin:important';
  static const review = 'builtin:review';

  /// The symbols, then the built-in texts, as the style panel offers them.
  static const builtIn = [
    check,
    cross,
    question,
    exclamation,
    important,
    review,
  ];

  /// Whether [key] names a stamp this version can place.
  static bool isValid(String key) =>
      builtIn.contains(key) ||
      (key.startsWith(DoxaMarker.stampTextPrefix) &&
          key.substring(DoxaMarker.stampTextPrefix.length).trim().isNotEmpty);

  /// The symbol [key] names, or null for a text.
  static StampSymbol? symbolOf(String key) =>
      key.startsWith(DoxaMarker.stampSymbolPrefix)
      ? StampSymbol.values.asNameMap()[key.substring(
          DoxaMarker.stampSymbolPrefix.length,
        )]
      : null;

  /// The colour a stamp starts with: ✓ green, ✗ red, ? blue, ! orange,
  /// texts red (maintainer decision 2026-12-16).
  static int defaultColour(String key) => switch (key) {
    check => 0xFF2F9E44,
    question => 0xFF1971C2,
    exclamation => 0xFFF08C00,
    _ => 0xFFE03131,
  };
}

/// Where presets are kept; `presets` table in the library database
/// (docs/plan/03-architecture.md §7), or memory in tests.
abstract interface class PresetStore {
  /// Rows by tool name and slot, each a [ToolPreset.toJson] map.
  Future<Map<(String, int), Map<String, Object?>>> readPresets();
  Future<void> writePreset(String tool, int slot, Map<String, Object?> style);

  /// Colour labels by colour, 0xRRGGBB (FR-MARK-011), as they change.
  Stream<Map<int, String>> watchColourLabels();

  /// Names [colour] (its alpha is ignored); a null, empty or blank [label]
  /// removes its name. Surrounding whitespace is trimmed.
  Future<void> setColourLabel(int colour, String? label);

  /// The user's own text stamps (FR-NOTE-006), oldest first, emitting on
  /// every change.
  Stream<List<String>> watchCustomStamps();

  /// Adds a text stamp (FR-NOTE-006). Surrounding whitespace is trimmed; a
  /// blank [text] throws [ArgumentError]. A text already there is left as
  /// it is, keeping its place.
  Future<void> addCustomStamp(String text);

  /// Removes a text stamp (FR-NOTE-006). Surrounding whitespace is trimmed;
  /// removing a text that is not there does nothing.
  Future<void> removeCustomStamp(String text);
}

final class MemoryPresetStore implements PresetStore {
  final rows = <(String, int), Map<String, Object?>>{};
  final colourLabels = <int, String>{};
  final customStamps = <String>[];
  final _labelChanges = StreamController<Map<int, String>>.broadcast();
  final _customStampChanges = StreamController<List<String>>.broadcast();

  @override
  Future<Map<(String, int), Map<String, Object?>>> readPresets() async =>
      Map.of(rows);

  @override
  Future<void> writePreset(
    String tool,
    int slot,
    Map<String, Object?> style,
  ) async => rows[(tool, slot)] = style;

  @override
  Stream<Map<int, String>> watchColourLabels() async* {
    yield Map.of(colourLabels);
    yield* _labelChanges.stream;
  }

  @override
  Future<void> setColourLabel(int colour, String? label) async {
    final key = colour & 0xFFFFFF;
    final name = label?.trim();
    if (name == null || name.isEmpty) {
      colourLabels.remove(key);
    } else {
      colourLabels[key] = name;
    }
    _labelChanges.add(Map.of(colourLabels));
  }

  @override
  Stream<List<String>> watchCustomStamps() {
    // The current list as the listener subscribes, then every change.
    StreamSubscription<List<String>>? changes;
    late final StreamController<List<String>> out;
    out = StreamController(
      onListen: () {
        out.add(List.of(customStamps));
        changes = _customStampChanges.stream.listen(out.add);
      },
      onCancel: () async {
        await changes?.cancel();
        await out.close();
      },
    );
    return out.stream;
  }

  @override
  Future<void> addCustomStamp(String text) async {
    final stamp = text.trim();
    if (stamp.isEmpty) {
      throw ArgumentError.value(text, 'text', 'A stamp cannot be blank');
    }
    if (!customStamps.contains(stamp)) {
      customStamps.add(stamp);
      _customStampChanges.add(List.of(customStamps));
    }
  }

  @override
  Future<void> removeCustomStamp(String text) async {
    final stamp = text.trim();
    if (customStamps.remove(stamp)) {
      _customStampChanges.add(List.of(customStamps));
    }
  }
}

/// The names of study colours (FR-MARK-011), by colour 0xRRGGBB, shared by
/// every document and kept in [PresetStore]. Listeners hear every change,
/// from this app or from the database.
final class StudyColourLabels extends ValueNotifier<Map<int, String>> {
  StudyColourLabels(this._store) : super(const {});

  final PresetStore _store;
  StreamSubscription<Map<int, String>>? _watch;

  /// The name of [colour] (its alpha is ignored), or null for none.
  String? of(int colour) => value[colour & 0xFFFFFF];

  /// Names [colour]; an empty or blank [label] removes its name.
  Future<void> rename(int colour, String? label) {
    final rgb = colour & 0xFFFFFF;
    final name = label?.trim() ?? '';
    // Shown at once; the store's echo confirms it.
    final next = {...value}..remove(rgb);
    if (name.isNotEmpty) next[rgb] = name;
    value = Map.unmodifiable(next);
    return _store.setColourLabel(rgb, name);
  }

  void _listen() {
    _watch ??= _store.watchColourLabels().listen(
      (labels) => value = Map.unmodifiable(labels),
      onError: (Object error) =>
          debugPrint('Doxa: cannot read colour labels: $error'),
    );
  }

  @override
  void dispose() {
    unawaited(_watch?.cancel());
    super.dispose();
  }
}

/// The user's own text stamps (FR-NOTE-006), oldest first, shared by every
/// document: the stamp tool's style panel offers them after the built-in
/// ones. A stamp already placed keeps its text when its entry goes.
final class CustomStamps extends ValueNotifier<List<String>> {
  CustomStamps(this._store) : super(const []);

  final PresetStore _store;
  StreamSubscription<List<String>>? _watch;

  /// Adds [text], trimmed; a text already there keeps its place.
  Future<void> add(String text) {
    final stamp = text.trim();
    // Shown at once; the store's echo confirms it.
    if (stamp.isNotEmpty && !value.contains(stamp)) {
      value = List.unmodifiable([...value, stamp]);
    }
    return _store.addCustomStamp(stamp);
  }

  /// Removes [text]; the stamps placed with it stay as they are.
  Future<void> remove(String text) {
    final stamp = text.trim();
    value = List.unmodifiable([
      for (final each in value)
        if (each != stamp) each,
    ]);
    return _store.removeCustomStamp(stamp);
  }

  void _listen() {
    _watch ??= _store.watchCustomStamps().listen(
      (stamps) => value = List.unmodifiable(stamps),
      onError: (Object error) =>
          debugPrint('Doxa: cannot read custom stamps: $error'),
    );
  }

  @override
  void dispose() {
    unawaited(_watch?.cancel());
    super.dispose();
  }
}

/// The toolbar's state, shared by every open document: the active tool,
/// each tool's presets and chosen preset, the dock edge and recent colours.
///
/// [onSettings] persists the dock edge, recent colours and lasso rotation
/// preference. Without it, those settings stay in memory.
final class AnnotationTools extends ChangeNotifier {
  AnnotationTools({
    PresetStore? store,
    this._edge = ToolbarEdge.top,
    List<int> recentColours = const [],
    this._lassoRotationSnap = true,
    this.onSettings,
    this._author,
  }) : _store = store ?? MemoryPresetStore(),
       _recent = List.of(recentColours) {
    colourLabels = StudyColourLabels(_store);
    customStamps = CustomStamps(_store);
    for (final tool in AnnotationTool.values) {
      _presets[tool] = defaultPresets(tool);
    }
  }

  static const maxRecentColours = 8;

  final PresetStore _store;
  final void Function({
    required ToolbarEdge edge,
    required List<int> recentColours,
    required bool lassoRotationSnap,
  })?
  onSettings;
  final String? Function()? _author;

  /// The names of study colours (FR-MARK-011), read by [load].
  late final StudyColourLabels colourLabels;

  /// The user's own text stamps (FR-NOTE-006), read by [load].
  late final CustomStamps customStamps;

  /// The fonts of text boxes, shared by every document.
  final TextBoxFonts fonts = TextBoxFonts();

  /// The author new annotations carry in `/T`, read from Settings each time
  /// one is made (FR-ANNO-006); null for none.
  String? get author => _author?.call();

  final _presets = <AnnotationTool, List<ToolPreset>>{};
  final _chosen = <AnnotationTool, int>{};

  /// The polygon chosen last, which the polygon button shows.
  ShapeChoice get lastPolygon => _lastPolygon;
  ShapeChoice _lastPolygon = ShapeChoice.polygons.first;

  /// The arrow chosen last, which the arrow button shows.
  ShapeChoice get lastArrow => _lastArrow;
  ShapeChoice _lastArrow = ShapeChoice.arrows.first;
  AnnotationTool? _active;
  ToolbarEdge _edge;
  final List<int> _recent;
  bool _lassoRotationSnap;
  Future<void> _saving = Future.value();

  /// The tool in use, or null when the page is only read. Sticky until
  /// another tool is chosen or the user goes back (§3).
  AnnotationTool? get active => _active;
  ToolbarEdge get edge => _edge;

  /// Whether the tool row is folded into a tab at its edge, to see more of
  /// the page; the active tool stays active.
  bool get collapsed => _collapsed;
  bool _collapsed = false;
  set collapsed(bool value) {
    if (_collapsed == value) return;
    _collapsed = value;
    notifyListeners();
  }

  List<int> get recentColours => List.unmodifiable(_recent);

  bool get lassoRotationSnap => _lassoRotationSnap;
  set lassoRotationSnap(bool value) {
    if (_lassoRotationSnap == value) return;
    _lassoRotationSnap = value;
    _settingsChanged();
  }

  List<ToolPreset> presets(AnnotationTool tool) =>
      List.unmodifiable(_presets[tool]!);
  int chosenIndex(AnnotationTool tool) => _chosen[tool] ?? 0;

  /// The preset [tool] draws with, or null for a tool without presets.
  ToolPreset? preset(AnnotationTool tool) {
    final presets = _presets[tool]!;
    return presets.isEmpty ? null : presets[chosenIndex(tool)];
  }

  /// Reads saved presets, and follows the colour labels and custom stamps;
  /// rows that do not fit a tool or slot are ignored.
  Future<void> load() async {
    colourLabels._listen();
    customStamps._listen();
    final rows = await _store.readPresets();
    for (final MapEntry(key: (name, slot), value: json) in rows.entries) {
      final tool = AnnotationTool.values.asNameMap()[name];
      if (tool == null || slot < 0 || slot >= _presets[tool]!.length) continue;
      final presets = _presets[tool]!;
      final saved = ToolPreset.fromJson(json, fallback: presets[slot]);
      // A shape keeps its slot: before each had one, a slot could change.
      presets[slot] = tool == AnnotationTool.shape
          ? saved.copyWith(shape: presets[slot].shape)
          : saved;
    }
    notifyListeners();
  }

  void select(AnnotationTool? tool) {
    if (_active == tool) return;
    _active = tool;
    notifyListeners();
  }

  void choosePreset(AnnotationTool tool, int index) {
    RangeError.checkValidIndex(index, _presets[tool]!, 'index');
    if (chosenIndex(tool) == index) return;
    _chosen[tool] = index;
    if (tool == AnnotationTool.shape) {
      final shape = _presets[tool]![index].shape;
      if (ShapeChoice.polygons.contains(shape)) _lastPolygon = shape;
      if (ShapeChoice.arrows.contains(shape)) _lastArrow = shape;
    }
    notifyListeners();
  }

  /// Changes a preset in place and saves it (FR-INK-009).
  void updatePreset(AnnotationTool tool, int index, ToolPreset preset) {
    final presets = _presets[tool]!;
    RangeError.checkValidIndex(index, presets, 'index');
    if (presets[index] == preset) return;
    if (presets[index].colour != preset.colour) _remember(preset.colour);
    presets[index] = preset;
    notifyListeners();
    final json = preset.toJson();
    _saving = _saving
        .then((_) => _store.writePreset(tool.name, index, json))
        .catchError(
          (Object error) => debugPrint('Doxa: cannot save a preset: $error'),
        );
  }

  void dock(ToolbarEdge edge) {
    if (_edge == edge) return;
    _edge = edge;
    _settingsChanged();
  }

  /// Adds a selection's colour to the same history as preset colours.
  void rememberColour(int colour) {
    if (_recent.firstOrNull == colour) return;
    _remember(colour);
    notifyListeners();
  }

  void _remember(int colour) {
    _recent
      ..remove(colour)
      ..insert(0, colour);
    if (_recent.length > maxRecentColours) _recent.removeLast();
    _saveSettings();
  }

  void _settingsChanged() {
    notifyListeners();
    _saveSettings();
  }

  void _saveSettings() {
    onSettings?.call(
      edge: _edge,
      recentColours: List.of(_recent),
      lassoRotationSnap: _lassoRotationSnap,
    );
  }

  /// Ink and notes copied with the lasso (FR-INK-008), shared by every
  /// open document so they can be pasted into another one; empty when
  /// nothing was copied.
  List<Annotation> clipboard = const [];

  /// Completes when every preset change so far is saved; for tests.
  Future<void> flush() => _saving;

  @override
  void dispose() {
    colourLabels.dispose();
    customStamps.dispose();
    fonts.dispose();
    super.dispose();
  }
}
