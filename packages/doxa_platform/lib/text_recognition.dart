// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:typed_data';

/// A recognised word and its box, in pixels from the top left of the image.
/// [confidence] goes from 0 to 100.
typedef RecognisedWord = ({
  String text,
  double confidence,
  int left,
  int top,
  int width,
  int height,
});

/// Recognises text on the device, without a network (FR-UTIL-001, ADR-0007).
abstract interface class TextRecognition {
  /// The words in a packed 8-bit grayscale image, one byte per pixel. Fails
  /// when stopped. One call at a time.
  Future<List<RecognisedWord>> recognise(
    Uint8List pixels,
    int width,
    int height,
  );

  /// Ends the current recognition early.
  void stop();
}
