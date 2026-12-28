// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:typed_data';

import 'package:doxa_pdf/features/reader/tesseract_recogniser.dart';
import 'package:doxa_platform/doxa_platform.dart';
import 'package:flutter_test/flutter_test.dart';

RecognisedWord _word(
  String text,
  double confidence, {
  int left = 10,
  int top = 20,
  int width = 30,
  int height = 8,
}) => (
  text: text,
  confidence: confidence,
  left: left,
  top: top,
  width: width,
  height: height,
);

final class _Platform implements TextRecognition {
  _Platform(this.results, {this.onCall});

  final List<List<RecognisedWord>> results;
  final void Function()? onCall;
  final images = <Uint8List>[];

  @override
  Future<List<RecognisedWord>> recognise(
    Uint8List pixels,
    int width,
    int height,
  ) async {
    images.add(pixels);
    onCall?.call();
    return results[images.length - 1];
  }

  @override
  void stop() {}
}

void main() {
  const width = 100, height = 60;
  final pixels = Uint8List(width * height)..[0] = 7;

  test('FR-UTIL-001 a page read with confidence is read once', () async {
    final platform = _Platform([
      [_word('upright', 92)],
    ]);
    final words = await TesseractRecogniser(platform)
        .recognise(pixels, width, height);
    expect(platform.images, hasLength(1));
    expect(words.single.turns, 0);
  });

  test('FR-UTIL-001 a page upside down is read turned, with its boxes back on '
      'the page', () async {
    final platform = _Platform([
      [_word('uMop', 47)],
      [_word('down', 92)],
    ]);
    final words = await TesseractRecogniser(platform)
        .recognise(pixels, width, height);
    expect(platform.images.last.last, 7);
    expect(platform.images.last.first, 0);
    expect(words, [
      (text: 'down', left: 60, top: 32, width: 30, height: 8, turns: 2),
    ]);
  });

  test('FR-UTIL-001 a page on its side keeps the way its text runs', () async {
    final side = [_word('side', 92, width: 8, height: 30), _word('a', 92)];
    final downwards = await TesseractRecogniser(_Platform([side]))
        .recognise(pixels, width, height);
    expect(downwards.map((word) => word.turns), [1, 1]);
    final upwards = await TesseractRecogniser(
      _Platform([
        [_word('apis', 47, width: 8, height: 30)],
        side,
      ]),
    ).recognise(pixels, width, height);
    expect(upwards.map((word) => word.turns), [3, 3]);
  });

  test('FR-UTIL-001 a poor scan that is no better turned stays as it was '
      'read', () async {
    final platform = _Platform([
      [_word('faint', 60)],
      [_word('juiej', 41)],
    ]);
    final words = await TesseractRecogniser(platform)
        .recognise(pixels, width, height);
    expect(platform.images, hasLength(2));
    expect((words.single.text, words.single.turns), ('faint', 0));
  });

  test('FR-UTIL-001 a stop between the two readings ends the page', () async {
    late final TesseractRecogniser recogniser;
    final platform = _Platform([
      [_word('uMop', 47)],
    ], onCall: () => recogniser.stop());
    recogniser = TesseractRecogniser(platform);
    await expectLater(
      recogniser.recognise(pixels, width, height),
      throwsStateError,
    );
    expect(platform.images, hasLength(1));
  });
}
