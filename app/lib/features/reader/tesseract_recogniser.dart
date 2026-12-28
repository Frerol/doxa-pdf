// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:isolate';
import 'dart:typed_data';

import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_platform/doxa_platform.dart';

import 'annotation_session.dart';

/// Tesseract on the device, for the recognition jobs (ADR-0007).
final class TesseractRecogniser implements OcrRecogniser {
  TesseractRecogniser(this._platform);

  final TextRecognition _platform;

  /// Below this mean confidence a page may be the wrong way up. Pages of text
  /// in real scans had 89 or more, upside down 47 (#414).
  static const doubtful = 75.0;

  int _stops = 0;

  /// Tesseract reads upright text, and text turned a quarter clockwise. What
  /// is upside down to it comes out as nonsense with a low confidence, so a
  /// doubtful page is read again turned half way, and the better one counts.
  @override
  Future<List<OcrWord>> recognise(
    Uint8List pixels,
    int width,
    int height,
  ) async {
    final stops = _stops;
    final words = await _platform.recognise(pixels, width, height);
    final confidence = _confidence(words);
    if (words.isEmpty || confidence >= doubtful) return _placed(words);

    final turned = await _halfTurn(pixels);
    if (stops != _stops) throw StateError('Recognition stopped');
    final again = await _platform.recognise(turned, width, height);
    if (_confidence(again) <= confidence) return _placed(words);
    return [
      for (final word in _placed(again))
        (
          text: word.text,
          left: width - word.left - word.width,
          top: height - word.top - word.height,
          width: word.width,
          height: word.height,
          turns: word.turns + 2,
        ),
    ];
  }

  static double _confidence(List<RecognisedWord> words) => words.isEmpty
      ? 0
      : words.fold(0.0, (sum, word) => sum + word.confidence) / words.length;

  /// The boxes do not say which way the text runs, but words of a few letters
  /// are wider than tall unless the page lies on its side.
  static List<OcrWord> _placed(List<RecognisedWord> words) {
    final long = words.where((word) => word.text.length >= 4);
    final tall = long.where((word) => word.height > word.width);
    final turns = tall.length * 2 > long.length ? 1 : 0;
    return [
      for (final word in words)
        (
          text: word.text,
          left: word.left,
          top: word.top,
          width: word.width,
          height: word.height,
          turns: turns,
        ),
    ];
  }

  @override
  void stop() {
    _stops++;
    _platform.stop();
  }
}

/// A page has millions of pixels: turned here, they would cost a frame.
Future<Uint8List> _halfTurn(Uint8List pixels) => Isolate.run(() {
  final last = pixels.length - 1;
  final turned = Uint8List(pixels.length);
  for (var i = 0; i <= last; i++) {
    turned[i] = pixels[last - i];
  }
  return turned;
});
