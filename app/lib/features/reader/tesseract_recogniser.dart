// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:typed_data';

import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_platform/doxa_platform.dart';

import 'annotation_session.dart';

/// Tesseract on the device, for the recognition jobs (ADR-0007).
final class TesseractRecogniser implements OcrRecogniser {
  TesseractRecogniser(this._platform);

  final TextRecognition _platform;

  @override
  Future<List<OcrWord>> recognise(
    Uint8List pixels,
    int width,
    int height,
  ) async => [
    for (final word in await _platform.recognise(pixels, width, height))
      (
        text: word.text,
        left: word.left,
        top: word.top,
        width: word.width,
        height: word.height,
      ),
  ];

  @override
  void stop() => _platform.stop();
}
