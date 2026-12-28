// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/stamp_input.dart';
import 'package:doxa_pdf/features/reader/stamp_painter.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import 'markup_input_test.dart' show sampleAt, screenOf;
import 'pen_input_test.dart' show PenHarness, penHarness;

typedef _Stamps = ({PenHarness h, StampInput input});

Future<_Stamps> _setUp(WidgetTester tester, {int rotation = 0}) async {
  final h = await penHarness(
    tester,
    FakePage(width: 400, height: 600, rotation: rotation),
  );
  h.tools.select(AnnotationTool.stamp);
  final input = StampInput(
    reader: h.reader,
    tools: h.tools,
    apply: () => (command) async {
      h.recorded.add(command);
      h.reader.annotations.apply(command);
    },
    builtInText: (key) => switch (key) {
      StampChoice.important => 'Importante',
      StampChoice.review => 'Revisar',
      _ => '',
    },
  );
  return (h: h, input: input);
}

/// A tap of [kind] at [at] (PDF user space of page 0) through [input].
Future<void> _tap(
  WidgetTester tester,
  _Stamps s,
  PdfPoint at, {
  PointerDeviceKind kind = PointerDeviceKind.stylus,
}) async {
  s.input.start(sampleAt(screenOf(s.h.reader, at)), kind);
  s.input.end();
  await tester.pump();
}

StampAnnotation _placed(_Stamps s) =>
    (s.h.recorded.last as AddAnnotations).annotations.single as StampAnnotation;

PdfPoint _centre(PdfRect r) =>
    PdfPoint((r.left + r.right) / 2, (r.bottom + r.top) / 2);

void main() {
  testWidgets('FR-NOTE-006 a stylus tap places the preset\'s symbol in its '
      'colour, centred on the tap, at 24 pt, one stamp per tap', (
    tester,
  ) async {
    final s = await _setUp(tester);
    s.h.tools.choosePreset(AnnotationTool.stamp, 1);
    final preset = s.h.tools.preset(AnnotationTool.stamp)!;
    await _tap(tester, s, const PdfPoint(200, 300));
    final stamp = _placed(s);
    expect(stamp.symbol, StampChoice.symbolOf(preset.stamp));
    expect(stamp.text, isNull);
    expect(stamp.color, preset.colour & 0xFFFFFF);
    expect(stamp.byDoxa, isTrue);
    expect(stamp.rect.width, closeTo(stampSymbolSide, 1e-9));
    expect(stamp.rect.height, closeTo(stampSymbolSide, 1e-9));
    final centre = _centre(stamp.rect);
    expect(centre.x, closeTo(200, 0.5));
    expect(centre.y, closeTo(300, 0.5));
    expect(s.h.reader.annotations.page(0)[stamp.id], stamp);

    // The tool stays on: the next tap places another.
    await _tap(tester, s, const PdfPoint(100, 100));
    expect(s.h.recorded, hasLength(2));
  });

  testWidgets('FR-NOTE-006 a built-in text is placed in the app\'s language '
      'and a text stamp is as wide as its text needs', (tester) async {
    final s = await _setUp(tester);
    final tools = s.h.tools;
    tools.updatePreset(
      AnnotationTool.stamp,
      0,
      tools
          .presets(AnnotationTool.stamp)[0]
          .copyWith(stamp: StampChoice.review),
    );
    await _tap(tester, s, const PdfPoint(200, 300));
    final review = _placed(s);
    expect(review.text, 'Revisar');
    expect(review.symbol, isNull);
    expect(review.rect.height, closeTo(stampTextHeight, 1e-9));
    expect(
      review.rect.width,
      closeTo(stampTextWidth('Revisar', stampTextHeight), 1e-6),
    );

    tools.updatePreset(
      AnnotationTool.stamp,
      0,
      tools
          .presets(AnnotationTool.stamp)[0]
          .copyWith(stamp: StampChoice.important),
    );
    await _tap(tester, s, const PdfPoint(200, 200));
    final important = _placed(s);
    expect(important.text, 'Importante');
    // A longer text, a wider stamp; both fit their text, not a fixed size.
    expect(important.rect.width, greaterThan(review.rect.width));
    expect(important.rect.width, greaterThan(important.rect.height));
  });

  for (final (rotation, turn) in [(90, 1), (180, 2), (270, 3)]) {
    testWidgets('FR-NOTE-006 a stamp stands upright on a page shown turned by '
        '$rotation°', (tester) async {
      final s = await _setUp(tester, rotation: rotation);
      const at = PdfPoint(200, 300);
      s.h.tools.updatePreset(
        AnnotationTool.stamp,
        0,
        s.h.tools
            .presets(AnnotationTool.stamp)[0]
            .copyWith(stamp: StampChoice.important),
      );
      await _tap(tester, s, at);
      final stamp = _placed(s);
      expect(stamp.rotation, turn);
      final corner = screenOf(
        s.h.reader,
        PdfPoint(stamp.rect.left, stamp.rect.bottom),
      );
      final opposite = screenOf(
        s.h.reader,
        PdfPoint(stamp.rect.right, stamp.rect.top),
      );
      final shown = Rect.fromPoints(corner, opposite);
      expect(shown.width, greaterThan(shown.height));
      expect(
        (shown.center - screenOf(s.h.reader, at)).distance,
        lessThan(1e-3),
      );
    });
  }

  testWidgets('FR-NOTE-006 a preset of a deleted custom stamp still places '
      'its text (#346)', (tester) async {
    final s = await _setUp(tester);
    final tools = s.h.tools;
    await tools.customStamps.add('See later');
    tools.updatePreset(
      AnnotationTool.stamp,
      0,
      tools.presets(AnnotationTool.stamp)[0].copyWith(stamp: 'text:See later'),
    );
    await tools.customStamps.remove('See later');
    await _tap(tester, s, const PdfPoint(200, 300));
    expect(_placed(s).text, 'See later');
  });

  testWidgets('FR-NOTE-006 a drag places nothing, a finger never places '
      'through the input, and nothing lands off the page', (tester) async {
    final s = await _setUp(tester);
    s.input.start(
      sampleAt(screenOf(s.h.reader, const PdfPoint(100, 300))),
      PointerDeviceKind.stylus,
    );
    s.input.update(sampleAt(screenOf(s.h.reader, const PdfPoint(160, 300))));
    s.input.end();
    await tester.pump();
    expect(s.h.recorded, isEmpty);

    expect(s.input.accepts(PointerDeviceKind.touch), isFalse);
    expect(s.input.accepts(PointerDeviceKind.stylus), isTrue);
    s.h.tools.select(AnnotationTool.pen);
    expect(s.input.accepts(PointerDeviceKind.stylus), isFalse);

    s.h.tools.select(AnnotationTool.stamp);
    // Far below the only page.
    final below =
        screenOf(s.h.reader, const PdfPoint(200, 0)) + const Offset(0, 400);
    expect(s.input.placeAt(below), isFalse);
    expect(s.h.recorded, isEmpty);
  });

  test('FR-NOTE-006 a preset keeps its stamp through JSON; an unknown or '
      'blank one falls back', () {
    final fallback = defaultPresets(AnnotationTool.stamp).first;
    final review = fallback.copyWith(stamp: StampChoice.review);
    expect(ToolPreset.fromJson(review.toJson(), fallback: fallback), review);
    final custom = fallback.copyWith(stamp: 'text:Ver depois');
    expect(
      ToolPreset.fromJson(custom.toJson(), fallback: fallback).stamp,
      'text:Ver depois',
    );
    for (final broken in ['symbol:star', 'text:  ', 'builtin:other', 42]) {
      expect(
        ToolPreset.fromJson({
          ...review.toJson(),
          'stamp': broken,
        }, fallback: fallback).stamp,
        fallback.stamp,
        reason: '$broken',
      );
    }
  });

  test('FR-NOTE-006 the stamp presets are ✓ green, ✗ red, ? blue and '
      '! orange (maintainer decision 2026-12-16)', () {
    final presets = defaultPresets(AnnotationTool.stamp);
    expect(
      [for (final p in presets) StampChoice.symbolOf(p.stamp)],
      [
        StampSymbol.check,
        StampSymbol.cross,
        StampSymbol.question,
        StampSymbol.exclamation,
      ],
    );
    expect(
      [for (final p in presets) p.colour],
      [0xFF2F9E44, 0xFFE03131, 0xFF1971C2, 0xFFF08C00],
    );
  });
}
