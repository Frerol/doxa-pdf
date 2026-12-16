// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../annotate/annotation_tools.dart';
import '../reader/color_mode.dart';
import '../reader/reader_geometry.dart';

/// App-wide settings (FR-SET-001, FR-SET-002, FR-VIEW-005, FR-VIEW-006,
/// FR-VIEW-013, FR-ANNO-006).
final class AppSettings {
  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.dynamicColor = true,
    this.languageCode,
    this.colorMode = PageColorMode.normal,
    this.customBackground = defaultCustomBackground,
    this.customText = defaultCustomText,
    this.keepScreenOn = false,
    this.annotationAutosave = true,
    this.backupOriginals = false,
    this.readerMode = ReaderMode.continuous,
    this.coverPage = true,
    this.tapZones = true,
    this.keepZoomOnTurn = true,
    this.fitMode = FitMode.width,
    this.zoomOutPastFit = false,
    this.toolbarEdge = ToolbarEdge.top,
    this.recentColours = const [],
    this.lassoRotationSnap = true,
    this.authorName = '',
    this.notePenHandwriting = false,
  });

  final ThemeMode themeMode;

  /// Use the system accent colour on Android 12+ (Material You).
  final bool dynamicColor;

  /// `en` or `pt`, or null to follow the system language.
  final String? languageCode;

  /// The page colour mode documents open with.
  final PageColorMode colorMode;
  final Color customBackground;
  final Color customText;

  /// Keep the screen on while a document is open.
  final bool keepScreenOn;
  final bool annotationAutosave;

  /// Keep each document's original before the first saved change
  /// (FR-SAVE-006); off by default (maintainer decision 2026-11-30).
  final bool backupOriginals;

  /// Layout defaults every document opens with (FR-VIEW-006); right to
  /// left is per document (FR-VIEW-019) and not kept here.
  final ReaderMode readerMode;
  final bool coverPage;
  final bool tapZones;
  final bool keepZoomOnTurn;

  /// How pages and spreads are sized at fit (FR-VIEW-004).
  final FitMode fitMode;

  /// Whether a pinch can make pages smaller than [fitMode] (#120).
  final bool zoomOutPastFit;

  /// Where the annotation tool row is docked on tablets (§7).
  final ToolbarEdge toolbarEdge;

  /// Colours last chosen for a preset, newest first (FR-ANNO-009).
  final List<int> recentColours;

  /// Whether lasso drags snap near multiples of 45 degrees (FR-INK-008).
  final bool lassoRotationSnap;

  /// The name new annotations carry in `/T` (FR-ANNO-006); empty by default.
  final String authorName;

  /// Whether the pen writes by hand into a note's text (#315). Off by
  /// default (maintainer decision 2026-12-16): the pen never types into the
  /// field, and a finger tap brings the keyboard.
  final bool notePenHandwriting;

  /// [authorName] for a new annotation, or null while it is blank, so no
  /// `/T` is written.
  String? get annotationAuthor {
    final name = authorName.trim();
    return name.isEmpty ? null : name;
  }

  AppSettings copyWith({
    ThemeMode? themeMode,
    bool? dynamicColor,
    String? Function()? languageCode,
    PageColorMode? colorMode,
    Color? customBackground,
    Color? customText,
    bool? keepScreenOn,
    bool? annotationAutosave,
    bool? backupOriginals,
    ReaderMode? readerMode,
    bool? coverPage,
    bool? tapZones,
    bool? keepZoomOnTurn,
    FitMode? fitMode,
    bool? zoomOutPastFit,
    ToolbarEdge? toolbarEdge,
    List<int>? recentColours,
    bool? lassoRotationSnap,
    String? authorName,
    bool? notePenHandwriting,
  }) => AppSettings(
    themeMode: themeMode ?? this.themeMode,
    dynamicColor: dynamicColor ?? this.dynamicColor,
    languageCode: languageCode == null ? this.languageCode : languageCode(),
    colorMode: colorMode ?? this.colorMode,
    customBackground: customBackground ?? this.customBackground,
    customText: customText ?? this.customText,
    keepScreenOn: keepScreenOn ?? this.keepScreenOn,
    annotationAutosave: annotationAutosave ?? this.annotationAutosave,
    backupOriginals: backupOriginals ?? this.backupOriginals,
    readerMode: readerMode ?? this.readerMode,
    coverPage: coverPage ?? this.coverPage,
    tapZones: tapZones ?? this.tapZones,
    keepZoomOnTurn: keepZoomOnTurn ?? this.keepZoomOnTurn,
    fitMode: fitMode ?? this.fitMode,
    zoomOutPastFit: zoomOutPastFit ?? this.zoomOutPastFit,
    toolbarEdge: toolbarEdge ?? this.toolbarEdge,
    recentColours: recentColours ?? this.recentColours,
    lassoRotationSnap: lassoRotationSnap ?? this.lassoRotationSnap,
    authorName: authorName ?? this.authorName,
    notePenHandwriting: notePenHandwriting ?? this.notePenHandwriting,
  );

  Map<String, Object?> toJson() => {
    'themeMode': themeMode.name,
    'dynamicColor': dynamicColor,
    'languageCode': languageCode,
    'colorMode': colorMode.name,
    'customBackground': customBackground.toARGB32(),
    'customText': customText.toARGB32(),
    'keepScreenOn': keepScreenOn,
    'annotationAutosave': annotationAutosave,
    'backupOriginals': backupOriginals,
    'readerMode': readerMode.name,
    'coverPage': coverPage,
    'tapZones': tapZones,
    'keepZoomOnTurn': keepZoomOnTurn,
    'fitMode': fitMode.name,
    'zoomOutPastFit': zoomOutPastFit,
    'toolbarEdge': toolbarEdge.name,
    'recentColours': recentColours,
    'lassoRotationSnap': lassoRotationSnap,
    'authorName': authorName,
    'notePenHandwriting': notePenHandwriting,
  };

  /// Reads settings written by [toJson]; unknown or broken values fall back
  /// to the defaults, so an old or damaged file never stops the app.
  factory AppSettings.fromJson(Map<String, Object?> json) {
    const defaults = AppSettings();
    T pick<T>(String key, T fallback) {
      final value = json[key];
      return value is T ? value : fallback;
    }

    E named<E extends Enum>(List<E> values, String key, E fallback) {
      final name = json[key];
      for (final value in values) {
        if (value.name == name) return value;
      }
      return fallback;
    }

    final language = json['languageCode'];
    final recent = json['recentColours'];
    return AppSettings(
      themeMode: named(ThemeMode.values, 'themeMode', defaults.themeMode),
      dynamicColor: pick('dynamicColor', defaults.dynamicColor),
      languageCode: language == 'en' || language == 'pt'
          ? language as String
          : null,
      colorMode: named(PageColorMode.values, 'colorMode', defaults.colorMode),
      customBackground: Color(
        pick('customBackground', defaults.customBackground.toARGB32()),
      ),
      customText: Color(pick('customText', defaults.customText.toARGB32())),
      keepScreenOn: pick('keepScreenOn', defaults.keepScreenOn),
      annotationAutosave: pick(
        'annotationAutosave',
        defaults.annotationAutosave,
      ),
      backupOriginals: pick('backupOriginals', defaults.backupOriginals),
      readerMode: named(ReaderMode.values, 'readerMode', defaults.readerMode),
      coverPage: pick('coverPage', defaults.coverPage),
      tapZones: pick('tapZones', defaults.tapZones),
      keepZoomOnTurn: pick('keepZoomOnTurn', defaults.keepZoomOnTurn),
      fitMode: named(FitMode.values, 'fitMode', defaults.fitMode),
      zoomOutPastFit: pick('zoomOutPastFit', defaults.zoomOutPastFit),
      toolbarEdge: named(
        ToolbarEdge.values,
        'toolbarEdge',
        defaults.toolbarEdge,
      ),
      recentColours: recent is List<Object?>
          ? [
              for (final colour in recent)
                if (colour is int && colour >= 0 && colour <= 0xffffffff)
                  colour,
            ].take(AnnotationTools.maxRecentColours).toList()
          : defaults.recentColours,
      lassoRotationSnap: pick('lassoRotationSnap', defaults.lassoRotationSnap),
      authorName: pick('authorName', defaults.authorName),
      notePenHandwriting: pick(
        'notePenHandwriting',
        defaults.notePenHandwriting,
      ),
    );
  }
}

/// Where settings are kept; injectable for tests.
abstract interface class SettingsStore {
  Future<Map<String, Object?>?> read();
  Future<void> write(Map<String, Object?> json);
}

/// Settings in a JSON file, written atomically (temp file, then rename).
final class FileSettingsStore implements SettingsStore {
  FileSettingsStore(this.directory);

  /// Resolves to the app's private data directory.
  final Future<String> directory;

  Future<File> get _file async => File('${await directory}/settings.json');

  @override
  Future<Map<String, Object?>?> read() async {
    try {
      final text = await (await _file).readAsString();
      final json = jsonDecode(text);
      return json is Map<String, Object?> ? json : null;
    } on Object {
      return null;
    }
  }

  @override
  Future<void> write(Map<String, Object?> json) async {
    final file = await _file;
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(json), flush: true);
    await temp.rename(file.path);
  }
}

/// Settings that live only in memory (tests, platforms without storage).
final class MemorySettingsStore implements SettingsStore {
  MemorySettingsStore([this.json]);
  Map<String, Object?>? json;

  @override
  Future<Map<String, Object?>?> read() async => json;

  @override
  Future<void> write(Map<String, Object?> json) async => this.json = json;
}

/// Holds the current settings and saves every change.
final class SettingsController extends ValueNotifier<AppSettings> {
  SettingsController(this._store) : super(const AppSettings());

  final SettingsStore _store;
  Future<void> _saving = Future.value();

  Future<void> load() async {
    final json = await _store.read();
    if (json != null) value = AppSettings.fromJson(json);
  }

  void update(AppSettings settings) {
    if (identical(settings, value)) return;
    value = settings;
    // Saves run one after another, so the file always ends with the last.
    _saving = _saving
        .then((_) => _store.write(settings.toJson()))
        .catchError(
          (Object error) => debugPrint('Doxa: cannot save settings: $error'),
        );
  }

  /// Completes when every change so far is saved; for tests.
  Future<void> flush() => _saving;
}
