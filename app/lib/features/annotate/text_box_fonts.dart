// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'text_font.dart';

/// The fonts of text boxes (FR-NOTE-007, ADR-0023), read once for the whole
/// app: their metrics for the layout, and their files for the PDF. Listeners
/// hear when more fonts are ready.
final class TextBoxFonts extends ChangeNotifier {
  static Future<Map<String, String>>? _systemFiles;
  static const _androidFontDirectories = [
    '/system/fonts',
    '/product/fonts',
    '/system_ext/fonts',
    '/vendor/fonts',
  ];

  bool _disposed = false;

  final _ready = <String, ({FontMetrics metrics, Uint8List bytes})>{};
  final _loading = <String, Future<void>>{};
  final _sent = Expando<Map<String, Future<void>>>();

  /// Whether [family] can be laid out and written now.
  bool isReady(String family) => _ready.containsKey(family);

  /// The metrics of [family], or null until [load] has read it.
  FontMetrics? metricsOf(String family) => _ready[family]?.metrics;

  /// The family name to draw [family] with in Flutter. A system font has a
  /// name of its own there, so it never replaces a font of the app.
  String paintFamily(String family) =>
      TextFont.values.any((font) => font.family == family)
      ? family
      : 'Doxa text: $family';

  /// The families, in order, that a box in [family] takes letters from: those
  /// that are ready of the chosen one and the bundled fonts.
  List<String> orderFor(String family) => [
    if (isReady(family)) family,
    for (final font in [TextFont.serif, TextFont.sans, TextFont.mono])
      if (font.family != family && isReady(font.family)) font.family,
  ];

  /// Lays [box] out with the fonts that are ready, or null without any. The
  /// runs' font indexes are those of [orderFor].
  TextBoxLayout? layout(TextBoxAnnotation box) {
    // Asked for while painting: it repaints once the font is read.
    if (!_loading.containsKey(box.fontFamily)) {
      unawaited(load([box.fontFamily]));
    }
    final order = orderFor(box.fontFamily);
    if (order.isEmpty) return null;
    return layoutTextBox(
      box.text,
      fontSize: box.fontSize,
      width: box.boxWidth,
      fonts: [for (final family in order) metricsOf(family)!],
    );
  }

  /// Reads the bundled fonts and [families]. One that is not on this device
  /// is left out.
  Future<void> load([Iterable<String> families = const []]) => Future.wait([
    for (final family in {
      for (final font in TextFont.values) font.family,
      ...families,
    })
      loadFamily(family),
  ]);

  /// Loads a single family so a font picker row need not touch other fonts.
  Future<void> loadFamily(String family) => _loading[family] ??= _read(family);

  /// The names of compatible system fonts, discovered on demand once per run.
  Future<List<String>> systemFamilies() async => List.unmodifiable(
    (await _availableFiles()).keys.where(
      (family) => !TextFont.values.any((font) => font.family == family),
    ),
  );

  static Future<Map<String, String>> _availableFiles() => Platform.isAndroid
      ? (_systemFiles ??= Isolate.run(
          () => scanSystemFontFiles(_androidFontDirectories),
        ))
      : Future.value(const {});

  Future<void> _read(String family) async {
    try {
      final bytes = await _file(family);
      if (bytes == null) return;
      final metrics = FontMetrics.parse(bytes);
      if (!TextFont.values.any((font) => font.family == family)) {
        final loader = FontLoader(paintFamily(family))
          ..addFont(Future.value(ByteData.sublistView(bytes)));
        await loader.load();
      }
      if (_disposed) return;
      _ready[family] = (metrics: metrics, bytes: bytes);
      notifyListeners();
    } on Object catch (error) {
      debugPrint('Doxa: cannot use the font $family: $error');
    }
  }

  Future<Uint8List?> _file(String family) async {
    for (final font in TextFont.values) {
      if (font.family == family) return font.load();
    }
    final path = (await _availableFiles())[family];
    return path == null ? null : File(path).readAsBytes();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// A font PDFium refuses is not used at all: the page would show letters
  /// that the PDF does not get.
  Future<void> _send(PdfEngine engine, String family) async {
    try {
      await engine.addFont(family, _ready[family]!.bytes);
    } on PdfEngineException catch (error) {
      debugPrint('Doxa: the PDF cannot use the font $family: $error');
      _ready.remove(family);
      if (!_disposed) notifyListeners();
    }
  }

  /// Gives [engine] every font that [boxes] can take letters from, before
  /// they are written.
  Future<void> addTo(
    PdfEngine engine,
    Iterable<TextBoxAnnotation> boxes,
  ) async {
    if (boxes.isEmpty) return;
    await load([for (final box in boxes) box.fontFamily]);
    final sent = _sent[engine] ??= {};
    await Future.wait([
      for (final family in {
        for (final box in boxes) ...orderFor(box.fontFamily),
      })
        sent[family] ??= _send(engine, family),
    ]);
  }
}

// Runs in the discovery isolate. Keep paths only so browsing does not retain
// font bytes or register faces that the user never sees.
@visibleForTesting
Map<String, String> scanSystemFontFiles(Iterable<String> directories) {
  final files = <String, String>{};
  for (final directory in directories) {
    try {
      final paths =
          Directory(directory)
              .listSync(followLinks: false)
              .whereType<File>()
              .map((file) => file.path)
              .where(
                (path) => RegExp(
                  r'\.(ttf|otf)$',
                  caseSensitive: false,
                ).hasMatch(path),
              )
              .toList()
            ..sort();
      for (final path in paths) {
        try {
          final family = FontMetrics.regularFamily(
            File(path).readAsBytesSync(),
          );
          if (family != null) {
            files.putIfAbsent(family, () => path);
          }
        } on FileSystemException {
          // A single unreadable font should not hide the rest.
        }
      }
    } on FileSystemException {
      // Some Android partitions have no accessible fonts directory.
    }
  }
  return {
    for (final family
        in files.keys.toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())))
      family: files[family]!,
  };
}
