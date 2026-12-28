// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

void main() {
  const rect = PdfRect(100, 120, 220, 180);

  StampAnnotation symbolStamp({
    StampSymbol symbol = StampSymbol.check,
    PdfRect rect = rect,
  }) => StampAnnotation(
    id: 'stamp',
    pageIndex: 0,
    rect: rect,
    symbol: symbol,
    color: 0x1971C2,
    opacity: 0.8,
    byDoxa: true,
  );

  StampAnnotation textStamp({String text = ' Review ', PdfRect rect = rect}) =>
      StampAnnotation(
        id: 'stamp',
        pageIndex: 0,
        rect: rect,
        text: text,
        color: 0x1971C2,
        opacity: 0.8,
        byDoxa: true,
      );

  group('T-27 FR-NOTE-006 stamps', () {
    test('require exactly one of a symbol and a text', () {
      StampAnnotation build({StampSymbol? symbol, String? text}) =>
          StampAnnotation(
            id: 'stamp',
            pageIndex: 0,
            rect: rect,
            symbol: symbol,
            text: text,
          );

      expect(build, throwsA(isA<AssertionError>()));
      expect(
        () => build(symbol: StampSymbol.check, text: 'Review'),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => build(symbol: StampSymbol.check, text: '   '),
        throwsA(isA<AssertionError>()),
      );
      expect(() => build(text: '   '), throwsA(isA<AssertionError>()));
      expect(build(text: ' Review ').text, 'Review');
      expect(build(symbol: StampSymbol.cross).symbol, StampSymbol.cross);
    });

    test('journal round trips a symbol and a text stamp', () {
      for (final original in [
        symbolStamp(),
        textStamp(),
        symbolStamp(symbol: StampSymbol.question),
        StampAnnotation(
          id: 'stamp',
          pageIndex: 0,
          rect: rect,
          text: 'Review',
          rotation: 3,
          byDoxa: true,
        ),
      ]) {
        final json = AnnotationJson.encode(original);
        final restored = AnnotationJson.decode(json) as StampAnnotation;
        expect(restored, original);
        expect(restored.hashCode, original.hashCode);
        expect(restored.symbol, original.symbol);
        expect(restored.text, original.text);
      }
      final json = AnnotationJson.encode(textStamp());
      expect(json['text'], 'Review');
      expect(json.containsKey('symbol'), isFalse);
      expect(AnnotationJson.encode(symbolStamp())['symbol'], 'check');

      expect(
        () => AnnotationJson.decode({
          ...AnnotationJson.encode(symbolStamp()),
          'symbol': 'unknown',
        }),
        throwsFormatException,
      );
      expect(
        () => AnnotationJson.decode({
          ...AnnotationJson.encode(textStamp()),
          'text': '   ',
        }),
        throwsFormatException,
      );
    });

    test('copyWith keeps the symbol or the text', () {
      final symbol = symbolStamp();
      expect(symbol.copyWith(color: 0xFF0000).symbol, StampSymbol.check);
      expect(symbol.copyWith(color: 0xFF0000).color, 0xFF0000);
      expect(
        symbol.copyWith(rect: const PdfRect(0, 0, 10, 10)).rect,
        const PdfRect(0, 0, 10, 10),
      );
      final text = textStamp();
      expect(text.copyWith(opacity: 0.4).text, 'Review');
      expect(text.copyWith(opacity: 0.4).opacity, 0.4);
      expect(symbol, isNot(textStamp()));
      expect(symbol.stampMarker, 'symbol:check');
      expect(text.stampMarker, 'text:Review');
      expect(
        StampAnnotation.decodeMarker('symbol:cross')?.symbol,
        StampSymbol.cross,
      );
      expect(
        StampAnnotation.decodeMarker('text: Important ')?.text,
        'Important',
      );
      expect(StampAnnotation.decodeMarker('unknown:value'), isNull);
      expect(StampAnnotation.decodeMarker('text:   '), isNull);
    });

    test(
      'moving changes only the rect; resizing scales it and never rotates',
      () {
        final moved =
            translateAnnotation(symbolStamp(), 5, -4) as StampAnnotation;
        expect(moved.rect, const PdfRect(105, 116, 225, 176));
        expect(moved.symbol, StampSymbol.check);

        const pivot = PdfPoint(100, 120);
        final resized = transformAnnotation(
          textStamp(),
          PdfAffine.scaling(2, 3, pivot),
        ) as StampAnnotation;
        expect(resized.rect, const PdfRect(100, 120, 340, 300));
        expect(resized.text, 'Review');

        // A rotated stamp becomes the box around its transformed corners;
        // the symbol stays upright.
        final rotation = PdfAffine.rotation(math.pi / 4, const PdfPoint(0, 0));
        final rotated =
            transformAnnotation(symbolStamp(), rotation) as StampAnnotation;
        final r = rect.normalized();
        final corners = [
          rotation.apply(PdfPoint(r.left, r.bottom)),
          rotation.apply(PdfPoint(r.right, r.bottom)),
          rotation.apply(PdfPoint(r.left, r.top)),
          rotation.apply(PdfPoint(r.right, r.top)),
        ];
        expect(
          rotated.rect,
          PdfRect(
            corners.map((p) => p.x).reduce(math.min),
            corners.map((p) => p.y).reduce(math.min),
            corners.map((p) => p.x).reduce(math.max),
            corners.map((p) => p.y).reduce(math.max),
          ),
        );
        expect(rotated.symbol, StampSymbol.check);
      },
    );

    test('marker values decode to a symbol or a text', () {
      expect(
        symbolStamp(symbol: StampSymbol.exclamation).stampMarker,
        'symbol:exclamation',
      );
      expect(textStamp(text: 'Importante').stampMarker, 'text:Importante');
      expect(StampAnnotation.decodeMarker('symbol:question')?.text, isNull);
      expect(StampAnnotation.decodeMarker('text:€ – ok')?.text, '€ – ok');
    });

    test('the review kind and excerpt name the stamp', () {
      expect(reviewKind(symbolStamp()), ReviewKind.stamp);
      expect(reviewKind(textStamp()), ReviewKind.stamp);
      expect(reviewExcerpt(textStamp(text: '  Review\tthis  ')), 'Review this');
      expect(reviewExcerpt(symbolStamp(symbol: StampSymbol.exclamation)), '!');
      final export = AnnotationExport(
        title: 'Study',
        annotations: [
          textStamp(text: 'Review'),
          symbolStamp(),
        ],
      );
      expect(export.count(), 2);
      expect(export.markdown(), contains('> Review'));
      expect(export.markdown(), contains('> ✓'));
    });
  });

  group('T-27 FR-NOTE-006 stampTextFitsStandardFont', () {
    test('accepts Portuguese and the WinAnsi repertoire', () {
      expect(stampTextFitsStandardFont('Revisão'), isTrue);
      expect(stampTextFitsStandardFont('€ – ok'), isTrue);
      expect(stampTextFitsStandardFont('“Aspas” — ção'), isTrue);
    });

    test('rejects scripts outside WinAnsi', () {
      expect(stampTextFitsStandardFont('Важно'), isFalse);
      expect(stampTextFitsStandardFont('Ελληνικά'), isFalse);
      expect(stampTextFitsStandardFont('日本語'), isFalse);
    });
  });
}
