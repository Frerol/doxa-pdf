// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/reader/reader_controller.dart';
import 'package:doxa_pdf/features/reader/reader_geometry.dart';
import 'package:doxa_pdf/features/reader/reader_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'test_images.dart';

final class _Input implements PageInput {
  _Input(this.kinds);
  Set<PointerDeviceKind> kinds;
  final events = <String>[];

  @override
  bool accepts(PointerDeviceKind kind) => kinds.contains(kind);
  @override
  void start(PageSample sample, PointerDeviceKind kind) =>
      events.add('start ${kind.name}');
  @override
  void update(PageSample sample) {
    if (events.last != 'update') events.add('update');
  }

  @override
  void end() => events.add('end');
  @override
  void cancel() => events.add('cancel');
}

Future<ReaderController> _show(WidgetTester tester, PageInput input) async {
  tester.view
    ..physicalSize = const Size(400, 600)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final engine = FakePdfEngine({
    'a.pdf': FakeDocument(
      pages: [
        for (var i = 0; i < 3; i++) const FakePage(width: 400, height: 600),
      ],
    ),
  });
  final opened = await engine.open(const FileSource('a.pdf')) as DocumentOpened;
  final decoder = await FakeDecoder.create(tester);
  final controller = ReaderController(
    engine: engine,
    document: opened.handle,
    info: opened.info,
    decoder: decoder.call,
  );
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: ReaderView(controller: controller, input: input),
    ),
  );
  // Zoomed in, so a one-finger drag would pan both ways.
  controller.zoomTo(2);
  await _settle(tester);
  return controller;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

Future<void> _drag(
  WidgetTester tester,
  PointerDeviceKind kind, {
  int pointer = 1,
}) async {
  final gesture = await tester.startGesture(
    const Offset(200, 300),
    kind: kind,
    pointer: pointer,
  );
  for (var i = 0; i < 10; i++) {
    await gesture.moveBy(const Offset(-10, -10));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await _settle(tester);
}

/// Its press moves the page, as the select tool's drag does.
final class _PanningInput extends _Input implements PanningInput {
  _PanningInput() : super({PointerDeviceKind.stylus});

  @override
  bool get panning => true;
}

void main() {
  testWidgets('ADR-0006 a stylus that annotates never pans', (tester) async {
    final input = _Input({PointerDeviceKind.stylus});
    final controller = await _show(tester, input);
    final offset = controller.offset;
    await _drag(tester, PointerDeviceKind.stylus);
    expect(controller.offset, offset);
    expect(input.events, ['start stylus', 'update', 'end']);
  });

  testWidgets('#424 a stylus that moves the page turns pages as a finger does, '
      'and never leaves the view between two', (tester) async {
    final controller = await _show(tester, _PanningInput());
    controller
      ..setOptions(const ReaderOptions(mode: ReaderMode.singlePage))
      ..fitPage();
    await _settle(tester);
    final start = controller.offset;

    // Slow and short: back to the same page.
    final slow = await tester.startGesture(
      const Offset(200, 300),
      kind: PointerDeviceKind.stylus,
    );
    await slow.moveBy(const Offset(-40, 0));
    expect(controller.offset, isNot(start));
    await slow.cancel();
    await tester.pumpAndSettle();
    expect(controller.offset, offsetMoreOrLessEquals(start, epsilon: 0.5));

    // Quick: the next page, from less than half of the way.
    final quick = await tester.startGesture(
      const Offset(300, 300),
      kind: PointerDeviceKind.stylus,
    );
    for (var i = 1; i <= 8; i++) {
      await quick.moveBy(
        const Offset(-15, 0),
        timeStamp: Duration(milliseconds: 10 * i),
      );
    }
    await quick.up(timeStamp: const Duration(milliseconds: 81));
    await tester.pumpAndSettle();
    expect(controller.currentPage, 1);
  });

  testWidgets('FR-INK-006 with stylus only, a finger pans and marks nothing', (
    tester,
  ) async {
    final input = _Input({PointerDeviceKind.stylus});
    final controller = await _show(tester, input);
    final offset = controller.offset;
    await _drag(tester, PointerDeviceKind.touch);
    expect(controller.offset, isNot(offset));
    expect(input.events, isEmpty);
  });

  testWidgets('FR-MARK-004 a finger that marks text does not pan or turn the '
      'page', (tester) async {
    final input = _Input({PointerDeviceKind.touch, PointerDeviceKind.stylus});
    final controller = await _show(tester, input);
    final offset = controller.offset;
    final page = controller.currentPage;
    await _drag(tester, PointerDeviceKind.touch);
    expect(controller.offset, offset);
    expect(controller.currentPage, page);
    expect(input.events, ['start touch', 'update', 'end']);
  });

  testWidgets('a second finger cancels the markup and pinches', (tester) async {
    final input = _Input({PointerDeviceKind.touch});
    final controller = await _show(tester, input);
    final zoom = controller.zoom;
    final first = await tester.startGesture(const Offset(150, 300));
    await first.moveBy(const Offset(0, 5));
    await tester.pump(const Duration(milliseconds: 16));
    final second = await tester.startGesture(
      const Offset(250, 300),
      pointer: 2,
    );
    for (var i = 0; i < 10; i++) {
      await first.moveBy(const Offset(-8, 0));
      await second.moveBy(const Offset(8, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await first.up();
    await second.up();
    await _settle(tester);
    expect(input.events.first, 'start touch');
    expect(input.events.last, 'cancel');
    expect(input.events, isNot(contains('end')));
    expect(controller.zoom, greaterThan(zoom));
  });

  test('FR-INK-007 the side button makes the stylus the eraser end', () {
    PointerDownEvent down(PointerDeviceKind kind, int buttons) =>
        PointerDownEvent(kind: kind, buttons: buttons);
    expect(
      inputKind(down(PointerDeviceKind.stylus, kPrimaryStylusButton)),
      PointerDeviceKind.invertedStylus,
    );
    expect(
      inputKind(down(PointerDeviceKind.stylus, kPrimaryButton)),
      PointerDeviceKind.stylus,
    );
    expect(
      inputKind(down(PointerDeviceKind.invertedStylus, kPrimaryButton)),
      PointerDeviceKind.invertedStylus,
    );
    // A finger never becomes an eraser.
    expect(
      inputKind(down(PointerDeviceKind.touch, kPrimaryStylusButton)),
      PointerDeviceKind.touch,
    );
  });
}
