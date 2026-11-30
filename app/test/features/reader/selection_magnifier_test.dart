// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/reader/reader_controller.dart';
import 'package:doxa_pdf/features/reader/reader_view.dart';
import 'package:doxa_pdf/features/reader/text_selection.dart';
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'test_images.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

void main() {
  const view = Size(800, 1000);
  final magnifier = find.byKey(const ValueKey('selection-magnifier'));

  testWidgets('#223 a magnifier follows the finger while it drags the '
      'selection, and goes when it lifts', (tester) async {
    tester.view
      ..physicalSize = view
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final engine = FakePdfEngine({
      'a.pdf': const FakeDocument(
        pages: [FakePage(text: 'hello world, study well')],
      ),
    });
    final opened =
        await engine.open(const FileSource('a.pdf')) as DocumentOpened;
    final decoder = await FakeDecoder.create(tester);
    final reader = ReaderController(
      engine: engine,
      document: opened.handle,
      info: opened.info,
      decoder: decoder.call,
    );
    addTearDown(reader.dispose);
    final selection = TextSelectionController(reader);
    addTearDown(selection.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderView(controller: reader, selection: selection),
      ),
    );
    await _settle(tester);

    // The centre of char [i] of the fake page's line, on the screen.
    Offset charAt(int i) {
      final rect = reader.documentRect(
        0,
        PdfRect(77.0 + i * 10, 706, 77.0 + i * 10, 706),
      )!;
      return (rect.topLeft - reader.offset) * reader.zoom;
    }

    final gesture = await tester.startGesture(charAt(1));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await _settle(tester);
    expect(selection.hasSelection, isTrue);
    for (var i = 2; i <= 8; i++) {
      await gesture.moveTo(charAt(i));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(magnifier, findsOneWidget);
    final centre = tester.getCenter(magnifier);
    // Above the finger, where the finger does not cover it.
    expect(centre.dy, lessThan(charAt(8).dy));
    expect(
      tester.widget<RawMagnifier>(magnifier).focalPointOffset,
      charAt(8) - centre,
    );

    await gesture.up();
    await tester.pump();
    expect(magnifier, findsNothing);
    expect(selection.text, 'hello world');
    await _settle(tester);
  });

  test('the magnifier stays inside the view and off the finger', () {
    const size = SelectionMagnifier.size;
    for (final point in const [
      Offset(400, 500), // middle
      Offset(5, 500), // left edge
      Offset(795, 500), // right edge
      Offset(400, 10), // top edge
      Offset(790, 10), // top right corner
      Offset(5, 995), // bottom left corner
    ]) {
      final centre = SelectionMagnifier.centreFor(point, view);
      final box = Rect.fromCenter(
        center: centre,
        width: size.width,
        height: size.height,
      );
      expect(box.left, greaterThanOrEqualTo(0), reason: '$point');
      expect(box.right, lessThanOrEqualTo(view.width), reason: '$point');
      expect(box.top, greaterThanOrEqualTo(0), reason: '$point');
      expect(box.bottom, lessThanOrEqualTo(view.height), reason: '$point');
      expect(box.contains(point), isFalse, reason: '$point');
    }
  });
}
