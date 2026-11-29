// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

void main() {
  const pivot = PdfPoint(2, -3);
  const point = PdfPoint(5, 7);
  final turn = PdfAffine.rotation(math.pi / 2, pivot);

  void expectPoint(PdfPoint actual, PdfPoint expected) {
    expect(actual.x, closeTo(expected.x, 1e-9));
    expect(actual.y, closeTo(expected.y, 1e-9));
  }

  test('FR-INK-008 composes in application order and inverts', () {
    final scale = PdfAffine.scaling(2, -3, pivot);
    const translate = PdfAffine.translation(3, 4);
    final composite = scale.then(turn).then(translate);
    expectPoint(
      composite.apply(point),
      translate.apply(turn.apply(scale.apply(point))),
    );
    expectPoint(composite.inverse().apply(composite.apply(point)), point);
    expectPoint(scale.apply(pivot), pivot);
    expect(scale.then(const PdfAffine.identity()), scale);
    expect(() => PdfAffine.scaling(0, 2, pivot).inverse(), throwsStateError);
  });

  test(
    'FR-INK-008 four quarter turns restore coordinates around a fixed pivot',
    () {
      expectPoint(turn.apply(pivot), pivot);
      expectPoint(turn.apply(point), const PdfPoint(-8, 0));
      expectPoint(turn.then(turn).then(turn).then(turn).apply(point), point);
    },
  );

  test('FR-INK-008 ink width follows area scale and pressure stays with each point', () {
    final ink = InkAnnotation(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      width: 2,
      byDoxa: true,
      tool: InkTool.highlighter,
      lineStyle: InkLineStyle.dotted,
      contents: 'Note',
      strokes: [
        InkStroke(const [pivot, point], pressures: const [0.25, 0.75]),
      ],
    );
    final scale = PdfAffine.scaling(2, 2, pivot);
    final scaled = transformAnnotation(ink, scale) as InkAnnotation;
    final rotated = transformAnnotation(ink, turn) as InkAnnotation;
    final reflected = transformAnnotation(
      ink,
      PdfAffine.scaling(-1, 4, pivot),
    ) as InkAnnotation;
    expect(scaled.width, closeTo(ink.width * 2, 1e-9));
    expect(rotated.width, closeTo(ink.width, 1e-9));
    expect(reflected.width, closeTo(ink.width * 2, 1e-9));
    expect(rotated.strokes.single.pressures, ink.strokes.single.pressures);
    expectPoint(rotated.strokes.single.points.last, turn.apply(point));
    expect(scaled.rect, const PdfRect(0, -5, 10, 19));

    final command = UpdateAnnotation(before: ink, after: rotated);
    final decoded = AnnotationCommand.fromJson(
      jsonDecode(jsonEncode(command.toJson())),
    ) as UpdateAnnotation;
    final store = AnnotationStore([ink])..apply(decoded);
    expect(store.page(0).values.single, rotated);
    expect(rotated, AnnotationJson.decode(AnnotationJson.encode(rotated)));
    store.apply(decoded.inverse());
    expect(store.page(0).values.single, ink);
  });

  test('FR-INK-008 markup retains its edge order after rotation', () {
    final markup = TextMarkup(
      id: DoxaMarker.newId(),
      pageIndex: 0,
      kind: MarkupKind.underline,
      text: 'Study',
      byDoxa: true,
      quads: const [
        PdfQuad(PdfPoint(1, 3), PdfPoint(5, 3), PdfPoint(1, 1), PdfPoint(5, 1)),
      ],
    );
    final rotated = transformAnnotation(markup, turn) as TextMarkup;
    final q = rotated.quads.single;
    expectPoint(q.p1, const PdfPoint(-4, -4));
    expectPoint(q.p2, const PdfPoint(-4, 0));
    expectPoint(q.p3, const PdfPoint(-2, -4));
    expectPoint(q.p4, const PdfPoint(-2, 0));
    expect(rotated.rect.left, closeTo(-4, 1e-9));
    expect(rotated.rect.top, closeTo(0, 1e-9));
    expect(rotated.text, markup.text);
  });
}
