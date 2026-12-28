// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/testing.dart';
import 'package:doxa_pdf/features/annotate/annotation_tools.dart';
import 'package:doxa_pdf/features/annotate/lasso_input.dart';
import 'package:doxa_pdf/features/annotate/tool_input.dart';
import 'package:doxa_pdf/features/reader/annotation_layer.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

import 'markup_input_test.dart' show sampleAt, screenOf;
import 'pen_input_test.dart' show PenHarness, penHarness;

InkAnnotation _ink(String id, double x, double y, {bool byDoxa = true}) =>
    InkAnnotation(
      id: id,
      pageIndex: 0,
      strokes: [
        InkStroke([PdfPoint(x, y), PdfPoint(x + 100, y + 60)]),
      ],
      width: 2,
      byDoxa: byDoxa,
    );

StampAnnotation _stamp(
  String id,
  PdfRect rect, {
  bool byDoxa = true,
  int flags = Annotation.printFlag,
}) => StampAnnotation(
  id: id,
  pageIndex: 0,
  rect: rect,
  symbol: StampSymbol.check,
  color: 0x2F9E44,
  flags: flags,
  byDoxa: byDoxa,
);

TextBoxAnnotation _textBox(
  String id,
  PdfRect rect, {
  bool byDoxa = true,
  int flags = Annotation.printFlag,
}) => TextBoxAnnotation(
  id: id,
  pageIndex: 0,
  rect: rect,
  text: 'Note',
  fontFamily: 'Manrope Text',
  fontSize: 12,
  color: 0xE03131,
  flags: flags,
  byDoxa: byDoxa,
);

typedef _Lasso = ({PenHarness h, LassoInput lasso});

/// Freehand ink and an arrow (FR-NOTE-004), which must stay an arrow.
const _shapes = <InkShape?>[null, InkShape.arrow];

/// The suffix of a test name for [shape].
String _as(InkShape? shape) => shape == null ? '' : ' (${shape.name})';

Future<_Lasso> _setUp(
  WidgetTester tester, {
  InkShape? shape,
  List<Annotation> more = const [],
}) async {
  final h = await penHarness(tester, const FakePage(width: 400, height: 600));
  h.reader.annotations.apply(
    AddAnnotations([
      ...more,
      _ink('inside', 100, 300).copyWith(shape: () => shape),
      _ink('outside', 250, 450),
      _ink('foreign', 110, 320, byDoxa: false),
      TextMarkup(
        id: 'markup',
        pageIndex: 0,
        kind: MarkupKind.highlight,
        quads: [PdfQuad.fromRect(const PdfRect(100, 280, 150, 292))],
        byDoxa: true,
      ),
    ]),
  );
  h.tools.select(AnnotationTool.lasso);
  final lasso = LassoInput(
    reader: h.reader,
    tools: h.tools,
    apply: () => (command) async {
      h.recorded.add(command);
      h.reader.annotations.apply(command);
    },
  );
  addTearDown(lasso.dispose);
  return (h: h, lasso: lasso);
}

/// Drags the stylus through [points] of page 0.
Future<void> _drag(WidgetTester tester, _Lasso l, List<PdfPoint> points) async {
  l.lasso.start(
    sampleAt(screenOf(l.h.reader, points.first)),
    PointerDeviceKind.stylus,
  );
  for (final p in points.skip(1)) {
    l.lasso.update(sampleAt(screenOf(l.h.reader, p)));
  }
  l.lasso.end();
  for (var i = 0; i < 3; i++) {
    await tester.pump();
  }
}

/// A closed lasso around (60..240, 260..400): the "inside" ink, the
/// markup and the foreign ink, not the "outside" ink.
const _around = [
  PdfPoint(60, 260),
  PdfPoint(240, 260),
  PdfPoint(240, 400),
  PdfPoint(60, 400),
  PdfPoint(60, 262),
];

List<PdfPoint> _line(PdfPoint from, PdfPoint to) => [
  for (var i = 0; i <= 10; i++)
    PdfPoint(
      from.x + (to.x - from.x) * i / 10,
      from.y + (to.y - from.y) * i / 10,
    ),
];

double _radians(num degrees) => degrees * math.pi / 180;

void main() {
  group('FR-INK-008 magnetic rotation snap', () {
    test('snaps near a 45-degree step on either side', () {
      expect(snapRotation(_radians(42.5)), math.pi / 4);
      expect(snapRotation(_radians(47.5)), math.pi / 4);
      expect(snapRotation(_radians(-43)), -math.pi / 4);
      expect(snapRotation(_radians(2)), 0);
    });

    test('keeps angles outside the snap tolerance', () {
      for (final degrees in [41.9, 48.1, -41.9, -48.1]) {
        final angle = _radians(degrees);
        expect(snapRotation(angle), angle);
      }
    });

    test('keeps exact steps', () {
      for (final step in [-2, -1, 0, 1, 2, 4]) {
        final angle = step * (math.pi / 4);
        expect(snapRotation(angle), angle);
      }
    });
  });

  testWidgets('FR-INK-008 the lasso selects Doxa ink only, inside it', (
    tester,
  ) async {
    final l = await _setUp(tester);
    await _drag(tester, l, _around);
    final selection = l.lasso.selection.value!;
    expect(selection.annotations.map((a) => a.id), ['inside']);
    expect(l.h.reader.lassoOverlay.value!.box, hasLength(4));
    expect(l.h.recorded, isEmpty);
  });

  for (final shape in _shapes) {
    testWidgets('FR-INK-008 a drag inside the box moves the ink, one step'
        '${_as(shape)}', (tester) async {
      final l = await _setUp(tester, shape: shape);
      await _drag(tester, l, _around);
      final before =
          l.lasso.selection.value!.annotations.single as InkAnnotation;
      await _drag(
        tester,
        l,
        _line(const PdfPoint(150, 330), const PdfPoint(180, 310)),
      );
      final group = l.h.recorded.single as CommandGroup;
      final update = group.commands.single as UpdateAnnotation;
      expect(update.before, before);
      final moved = update.after as InkAnnotation;
      final from = before.strokes.single.points.first;
      final to = moved.strokes.single.points.first;
      expect(to.x - from.x, closeTo(30, 0.5));
      expect(to.y - from.y, closeTo(-20, 0.5));
      expect(moved.width, before.width);
      expect(moved.shape, shape);
      // The page draws the ink again, now at its new place.
      expect(
        l.h.reader.drawnAnnotations(0).map((a) => a.id),
        contains('inside'),
      );
      expect(l.h.reader.annotations.page(0)['inside'], moved);
      l.h.reader.annotations.apply(group.inverse());
      expect(l.h.reader.annotations.page(0)['inside'], before);
    });

    testWidgets('FR-INK-008 a corner resizes about the opposite corner'
        '${_as(shape)}', (tester) async {
      final l = await _setUp(tester, shape: shape);
      await _drag(tester, l, _around);
      final selection = l.lasso.selection.value!;
      final before = selection.annotations.single as InkAnnotation;
      final [corner, _, opposite, _] = selection.box;
      // Pull the corner away from the opposite one, doubling the diagonal.
      final far = PdfPoint(
        opposite.x + (corner.x - opposite.x) * 2,
        opposite.y + (corner.y - opposite.y) * 2,
      );
      await _drag(tester, l, _line(corner, far));
      final update =
          (l.h.recorded.single as CommandGroup).commands.single
              as UpdateAnnotation;
      final after = update.after as InkAnnotation;
      expect(after.shape, shape);
      expect(after.width, closeTo(before.width * 2, 0.05));
      expect(
        after.rect.right - after.rect.left,
        greaterThan((before.rect.right - before.rect.left) * 1.8),
      );
    });
  }

  for (final shape in _shapes) {
    for (final (snap, dragDegrees, expectedDegrees) in [
      (true, 90, 90),
      (true, 43, 45),
      (false, 43, 43),
    ]) {
      testWidgets(
        'FR-INK-008 a $dragDegrees° rotation drag turns ink by $expectedDegrees° '
        'with snapping ${snap ? 'on' : 'off'}${_as(shape)}',
        (tester) async {
          final l = await _setUp(tester, shape: shape);
          if (!snap) l.h.tools.lassoRotationSnap = false;
          await _drag(tester, l, _around);
          final selection = l.lasso.selection.value!;
          final before = selection.annotations.single as InkAnnotation;
          final corners = [
            for (final p in selection.box) screenOf(l.h.reader, p),
          ];
          final handle = lassoRotateHandle(corners);
          final centre =
              corners.reduce((a, b) => a + b) / corners.length.toDouble();
          final arm = handle - centre;
          l.lasso.start(sampleAt(handle), PointerDeviceKind.stylus);
          for (var i = 1; i <= 10; i++) {
            final t = i / 10 * _radians(dragDegrees);
            l.lasso.update(
              sampleAt(
                centre +
                    Offset(
                      arm.dx * math.cos(t) - arm.dy * math.sin(t),
                      arm.dx * math.sin(t) + arm.dy * math.cos(t),
                    ),
              ),
            );
          }
          l.lasso.end();
          await tester.pump();
          final after =
              ((l.h.recorded.single as CommandGroup).commands.single
                          as UpdateAnnotation)
                      .after
                  as InkAnnotation;
          final a = before.strokes.single.points,
              b = after.strokes.single.points;
          final was = math.atan2(a[1].y - a[0].y, a[1].x - a[0].x);
          final now = math.atan2(b[1].y - b[0].y, b[1].x - b[0].x);
          final turn = (now - was).abs() % (2 * math.pi);
          expect(
            math.min(turn, 2 * math.pi - turn),
            closeTo(_radians(expectedDegrees), 1e-9),
          );
          expect(after.shape, shape);
          expect(after.width, closeTo(before.width, 1e-9));
        },
      );
    }
  }

  testWidgets('FR-INK-008 snapping holds the selection at 0°, 45°, 90°… '
      'after a free turn', (tester) async {
    final l = await _setUp(tester);
    await _drag(tester, l, _around);
    final original =
        l.lasso.selection.value!.annotations.single as InkAnnotation;

    /// Turns the selection by [degrees] with its rotation handle.
    Future<void> turn(double degrees) async {
      final selection = l.lasso.selection.value!;
      final corners = [for (final p in selection.box) screenOf(l.h.reader, p)];
      final handle = lassoRotateHandle(corners);
      final centre =
          corners.reduce((a, b) => a + b) / corners.length.toDouble();
      final arm = handle - centre;
      l.lasso.start(sampleAt(handle), PointerDeviceKind.stylus);
      for (var i = 1; i <= 10; i++) {
        final t = i / 10 * _radians(degrees);
        l.lasso.update(
          sampleAt(
            centre +
                Offset(
                  arm.dx * math.cos(t) - arm.dy * math.sin(t),
                  arm.dx * math.sin(t) + arm.dy * math.cos(t),
                ),
          ),
        );
      }
      l.lasso.end();
      await tester.pump();
    }

    // A free 25° turn, then 22° more with snapping: 47° in all, held at
    // 45°; snapping the second turn alone would leave it free.
    l.h.tools.lassoRotationSnap = false;
    await turn(25);
    l.h.tools.lassoRotationSnap = true;
    await turn(22);
    final after = l.lasso.selection.value!.annotations.single as InkAnnotation;
    final a = original.strokes.single.points, b = after.strokes.single.points;
    final was = math.atan2(a[1].y - a[0].y, a[1].x - a[0].x);
    final now = math.atan2(b[1].y - b[0].y, b[1].x - b[0].x);
    final total = (now - was).abs() % (2 * math.pi);
    expect(math.min(total, 2 * math.pi - total), closeTo(_radians(45), 1e-9));
  });

  group('FR-NOTE-006 stamps (#344)', () {
    final inside = _stamp('stamp', const PdfRect(180, 340, 204, 364));

    testWidgets('the lasso selects Doxa stamps whose centre is inside it, '
        'never foreign or locked ones', (tester) async {
      final l = await _setUp(
        tester,
        more: [
          inside,
          _stamp(
            'foreign-stamp',
            const PdfRect(70, 270, 94, 294),
            byDoxa: false,
          ),
          _stamp(
            'locked-stamp',
            const PdfRect(70, 360, 94, 384),
            flags: Annotation.printFlag | Annotation.lockedFlag,
          ),
          // Its corner is inside the lasso, its centre is not.
          _stamp('edge-stamp', const PdfRect(230, 390, 260, 420)),
        ],
      );
      await _drag(tester, l, _around);
      expect(l.lasso.selection.value!.annotations.map((a) => a.id).toSet(), {
        'inside',
        'stamp',
      });
    });

    testWidgets('a drag inside the box moves a stamp in one undo step, and '
        'a corner resizes it', (tester) async {
      final l = await _setUp(tester, more: [inside]);
      l.lasso.select(0, [inside]);
      await tester.pump();
      await _drag(
        tester,
        l,
        _line(const PdfPoint(192, 352), const PdfPoint(222, 332)),
      );
      final move =
          (l.h.recorded.single as CommandGroup).commands.single
              as UpdateAnnotation;
      final moved = move.after as StampAnnotation;
      expect(moved.rect.left - inside.rect.left, closeTo(30, 0.5));
      expect(moved.rect.bottom - inside.rect.bottom, closeTo(-20, 0.5));
      expect(moved.rect.width, closeTo(inside.rect.width, 1e-9));
      expect(moved.symbol, StampSymbol.check);
      expect(l.h.reader.annotations.page(0)['stamp'], moved);

      final [corner, _, opposite, _] = l.lasso.selection.value!.box;
      await _drag(
        tester,
        l,
        _line(
          corner,
          PdfPoint(
            opposite.x + (corner.x - opposite.x) * 2,
            opposite.y + (corner.y - opposite.y) * 2,
          ),
        ),
      );
      final resized =
          ((l.h.recorded.last as CommandGroup).commands.single
                      as UpdateAnnotation)
                  .after
              as StampAnnotation;
      expect(resized.rect.width, closeTo(moved.rect.width * 2, 0.5));
      expect(resized.rect.height, closeTo(moved.rect.height * 2, 0.5));
    });

    testWidgets('turning a selection by 45° keeps its stamps upright and '
        'their size; only their centre moves', (tester) async {
      final l = await _setUp(tester, more: [inside]);
      final ink = l.h.reader.annotations.page(0)['inside']!;
      l.lasso.select(0, [ink, inside]);
      await tester.pump();
      final corners = [
        for (final p in l.lasso.selection.value!.box) screenOf(l.h.reader, p),
      ];
      final handle = lassoRotateHandle(corners);
      final centre =
          corners.reduce((a, b) => a + b) / corners.length.toDouble();
      final arm = handle - centre;
      l.lasso.start(sampleAt(handle), PointerDeviceKind.stylus);
      for (var i = 1; i <= 10; i++) {
        final t = i / 10 * _radians(45);
        l.lasso.update(
          sampleAt(
            centre +
                Offset(
                  arm.dx * math.cos(t) - arm.dy * math.sin(t),
                  arm.dx * math.sin(t) + arm.dy * math.cos(t),
                ),
          ),
        );
      }
      l.lasso.end();
      await tester.pump();
      final turned = (l.h.recorded.single as CommandGroup).commands
          .whereType<UpdateAnnotation>()
          .map((u) => u.after)
          .whereType<StampAnnotation>()
          .single;
      expect(turned.rect.width, closeTo(inside.rect.width, 1e-9));
      expect(turned.rect.height, closeTo(inside.rect.height, 1e-9));
      final was = PdfPoint(
        (inside.rect.left + inside.rect.right) / 2,
        (inside.rect.bottom + inside.rect.top) / 2,
      );
      final now = PdfPoint(
        (turned.rect.left + turned.rect.right) / 2,
        (turned.rect.bottom + turned.rect.top) / 2,
      );
      expect((now.x - was.x).abs() + (now.y - was.y).abs(), greaterThan(10));
    });
  });

  group('FR-NOTE-003 text boxes', () {
    final inside = _textBox('text-box', const PdfRect(180, 340, 204, 364));

    testWidgets('the lasso selects Doxa text boxes whose centre is inside '
        'it, never foreign or locked ones', (tester) async {
      final l = await _setUp(
        tester,
        more: [
          inside,
          _textBox(
            'foreign-box',
            const PdfRect(70, 270, 94, 294),
            byDoxa: false,
          ),
          _textBox(
            'locked-box',
            const PdfRect(70, 360, 94, 384),
            flags: Annotation.printFlag | Annotation.lockedFlag,
          ),
          // Its corner is inside the lasso, its centre is not.
          _textBox('edge-box', const PdfRect(230, 390, 260, 420)),
        ],
      );
      await _drag(tester, l, _around);
      expect(l.lasso.selection.value!.annotations.map((a) => a.id).toSet(), {
        'inside',
        'text-box',
      });
    });

    testWidgets('a drag inside the box moves a text box in one undo step, '
        'keeping its style and size', (tester) async {
      final l = await _setUp(tester, more: [inside]);
      l.lasso.select(0, [inside]);
      await tester.pump();
      await _drag(
        tester,
        l,
        _line(const PdfPoint(192, 352), const PdfPoint(222, 332)),
      );
      final update =
          (l.h.recorded.single as CommandGroup).commands.single
              as UpdateAnnotation;
      final moved = update.after as TextBoxAnnotation;
      expect(moved.rect.left - inside.rect.left, closeTo(30, 0.5));
      expect(moved.rect.bottom - inside.rect.bottom, closeTo(-20, 0.5));
      expect(moved.rect.width, closeTo(inside.rect.width, 1e-9));
      expect(moved.rect.height, closeTo(inside.rect.height, 1e-9));
      expect(moved.text, inside.text);
      expect(moved.fontFamily, inside.fontFamily);
      expect(moved.fontSize, inside.fontSize);
      expect(moved.rotation, inside.rotation);
      expect(l.h.reader.annotations.page(0)['text-box'], moved);
    });

    testWidgets('turning or resizing a selection never turns or resizes a '
        'text box', (tester) async {
      final l = await _setUp(tester, more: [inside]);
      final ink = l.h.reader.annotations.page(0)['inside']!;
      l.lasso.select(0, [ink, inside]);
      await tester.pump();
      final corners = [
        for (final p in l.lasso.selection.value!.box) screenOf(l.h.reader, p),
      ];
      final handle = lassoRotateHandle(corners);
      final centre =
          corners.reduce((a, b) => a + b) / corners.length.toDouble();
      final arm = handle - centre;
      l.lasso.start(sampleAt(handle), PointerDeviceKind.stylus);
      for (var i = 1; i <= 10; i++) {
        final t = i / 10 * _radians(45);
        l.lasso.update(
          sampleAt(
            centre +
                Offset(
                  arm.dx * math.cos(t) - arm.dy * math.sin(t),
                  arm.dx * math.sin(t) + arm.dy * math.cos(t),
                ),
          ),
        );
      }
      l.lasso.end();
      await tester.pump();
      final turned = (l.h.recorded.single as CommandGroup).commands
          .whereType<UpdateAnnotation>()
          .map((u) => u.after)
          .whereType<TextBoxAnnotation>()
          .single;
      expect(turned.rotation, inside.rotation);
      expect(turned.rect.width, closeTo(inside.rect.width, 1e-9));
      expect(turned.rect.height, closeTo(inside.rect.height, 1e-9));

      final selection = l.lasso.selection.value!;
      final [corner, _, opposite, _] = selection.box;
      await _drag(
        tester,
        l,
        _line(
          corner,
          PdfPoint(
            opposite.x + (corner.x - opposite.x) * 2,
            opposite.y + (corner.y - opposite.y) * 2,
          ),
        ),
      );
      final resized = (l.h.recorded.last as CommandGroup).commands
          .whereType<UpdateAnnotation>()
          .map((u) => u.after)
          .whereType<TextBoxAnnotation>()
          .single;
      expect(resized.rotation, inside.rotation);
      expect(resized.rect.width, closeTo(inside.rect.width, 1e-9));
      expect(resized.rect.height, closeTo(inside.rect.height, 1e-9));
    });
  });

  group('FR-NOTE-004 rectangles and ellipses (#234)', () {
    ShapeAnnotation shape(
      String id,
      PdfRect rect, {
      bool byDoxa = true,
      int flags = Annotation.printFlag,
    }) => ShapeAnnotation(
      id: id,
      pageIndex: 0,
      kind: ShapeKind.rectangle,
      rect: rect,
      width: 2,
      flags: flags,
      byDoxa: byDoxa,
    );
    final inside = shape('shape', const PdfRect(150, 330, 210, 370));

    testWidgets('the lasso selects shapes at least half inside it, never '
        'foreign or locked ones', (tester) async {
      final l = await _setUp(
        tester,
        more: [
          inside,
          shape(
            'foreign-shape',
            const PdfRect(70, 270, 94, 294),
            byDoxa: false,
          ),
          shape(
            'locked-shape',
            const PdfRect(70, 360, 94, 384),
            flags: Annotation.printFlag | Annotation.lockedFlag,
          ),
          // Mostly beyond the lasso's right side.
          shape('edge-shape', const PdfRect(220, 300, 330, 390)),
        ],
      );
      await _drag(tester, l, _around);
      expect(l.lasso.selection.value!.annotations.map((a) => a.id).toSet(), {
        'inside',
        'shape',
      });
    });

    /// Turns the selection of [inside] by [degrees]; the shape after it.
    Future<ShapeAnnotation> turn(WidgetTester tester, double degrees) async {
      final l = await _setUp(tester, more: [inside]);
      final ink = l.h.reader.annotations.page(0)['inside']!;
      l.lasso.select(0, [ink, inside]);
      await tester.pump();
      final corners = [
        for (final p in l.lasso.selection.value!.box) screenOf(l.h.reader, p),
      ];
      final handle = lassoRotateHandle(corners);
      final centre =
          corners.reduce((a, b) => a + b) / corners.length.toDouble();
      final arm = handle - centre;
      l.lasso.start(sampleAt(handle), PointerDeviceKind.stylus);
      for (var i = 1; i <= 10; i++) {
        final t = i / 10 * _radians(degrees);
        l.lasso.update(
          sampleAt(
            centre +
                Offset(
                  arm.dx * math.cos(t) - arm.dy * math.sin(t),
                  arm.dx * math.sin(t) + arm.dy * math.cos(t),
                ),
          ),
        );
      }
      l.lasso.end();
      await tester.pump();
      return l.h.reader.annotations.page(0)['shape']! as ShapeAnnotation;
    }

    testWidgets('a turn by 45° keeps a shape upright at its size', (
      tester,
    ) async {
      final turned = await turn(tester, 45);
      expect(turned.rect.width, closeTo(inside.rect.width, 1e-6));
      expect(turned.rect.height, closeTo(inside.rect.height, 1e-6));
      expect(turned.rect, isNot(inside.rect));
    });

    testWidgets('a quarter turn swaps the sides of a shape', (tester) async {
      final turned = await turn(tester, 90);
      expect(turned.rect.width, closeTo(inside.rect.height, 1e-6));
      expect(turned.rect.height, closeTo(inside.rect.width, 1e-6));
    });
  });

  testWidgets('with the pen, a stroke outside the box draws and lets the '
      'selection go; a finger outside it is left to pan (#234)', (
    tester,
  ) async {
    final l = await _setUp(tester);
    l.h.tools.select(AnnotationTool.pen);
    final ink = l.h.reader.annotations.page(0)['inside']!;
    l.lasso.select(0, [ink]);
    final input = ToolInput([l.h.input, l.lasso]);
    final outside = screenOf(l.h.reader, const PdfPoint(300, 150));
    expect(input.grabs(outside, PointerDeviceKind.touch), isFalse);
    expect(input.accepts(PointerDeviceKind.touch), isFalse);
    input
      ..start(sampleAt(outside), PointerDeviceKind.stylus)
      ..update(sampleAt(outside + const Offset(40, 0)))
      ..end();
    await tester.pump();
    expect(l.lasso.selection.value, isNull);
    expect(l.h.recorded.single, isA<AddAnnotations>());
  });

  testWidgets('a tap outside the box clears the selection', (tester) async {
    final l = await _setUp(tester);
    await _drag(tester, l, _around);
    await _drag(tester, l, [const PdfPoint(300, 100)]);
    expect(l.lasso.selection.value, isNull);
    expect(l.h.reader.lassoOverlay.value, isNull);
    expect(l.h.recorded, isEmpty);
  });

  testWidgets('FR-INK-008 a long press offers to paste after a copy', (
    tester,
  ) async {
    final l = await _setUp(tester);
    l.lasso.start(
      sampleAt(screenOf(l.h.reader, const PdfPoint(300, 100))),
      PointerDeviceKind.stylus,
    );
    await tester.pump(LassoInput.longPress * 2);
    // Nothing copied: nothing to paste.
    expect(l.lasso.pasteAt.value, isNull);
    l.lasso.end();

    l.h.tools.clipboard = [_ink('copied', 0, 0)];
    l.lasso.start(
      sampleAt(screenOf(l.h.reader, const PdfPoint(300, 100))),
      PointerDeviceKind.stylus,
    );
    await tester.pump(LassoInput.longPress * 2);
    final target = l.lasso.pasteAt.value!;
    expect(target.page, 0);
    expect(target.point.x, closeTo(300, 0.5));
    l.lasso.end();
  });

  testWidgets('the lasso takes a stylus or a mouse, never a finger', (
    tester,
  ) async {
    final l = await _setUp(tester);
    expect(l.lasso.accepts(PointerDeviceKind.stylus), isTrue);
    expect(l.lasso.accepts(PointerDeviceKind.mouse), isTrue);
    expect(l.lasso.accepts(PointerDeviceKind.touch), isFalse);
    // The eraser end belongs to the eraser.
    expect(l.lasso.accepts(PointerDeviceKind.invertedStylus), isFalse);
    l.h.tools.select(AnnotationTool.pen);
    expect(l.lasso.accepts(PointerDeviceKind.stylus), isFalse);
  });
}
