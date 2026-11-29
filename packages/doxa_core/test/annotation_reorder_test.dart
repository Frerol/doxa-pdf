// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

void main() {
  test('FR-INK-008 reorder round-trips and restores layer order on undo', () {
    InkAnnotation ink(String id) => InkAnnotation(
      id: id,
      pageIndex: 0,
      width: 1,
      byDoxa: true,
      strokes: [
        InkStroke(const [PdfPoint(5, 5)]),
      ],
    );
    final a = ink('a');
    final b = ink('b');
    const foreign = OtherAnnotation(
      id: 'foreign',
      pageIndex: 0,
      rect: PdfRect(0, 0, 1, 1),
      subtype: 'Text',
    );
    final store = AnnotationStore([foreign, a, b]);
    final command = ReorderAnnotations(
      pageIndex: 0,
      before: ['a', 'b'],
      after: ['b', 'a'],
    );
    final decoded = AnnotationCommand.fromJson(
      jsonDecode(jsonEncode(command.toJson())),
    );
    expect(decoded.pageIndexes, {0});
    store.apply(decoded);
    expect(store.page(0).values, [foreign, b, a]);
    store.apply(decoded.inverse());
    expect(store.page(0).values, [foreign, a, b]);

    expect(
      () => store.apply(
        CommandGroup([
          DeleteAnnotations([a]),
          decoded,
        ]),
      ),
      throwsStateError,
    );
    expect(store.page(0).values, [foreign, a, b]);
  });

  test('FR-INK-008 blocks move one step without changing internal order', () {
    const order = ['a', 'b', 'c', 'd', 'e', 'f'];
    expect(bringAnnotationsForward(order, {'b', 'c', 'e', 'f'}), [
      'a',
      'd',
      'b',
      'c',
      'e',
      'f',
    ]);
    expect(sendAnnotationsBack(order, {'a', 'b', 'd', 'e'}), [
      'a',
      'b',
      'd',
      'e',
      'c',
      'f',
    ]);
    expect(bringAnnotationsForward(order, {'a', 'c'}), [
      'b',
      'a',
      'd',
      'c',
      'e',
      'f',
    ]);
    expect(sendAnnotationsBack(order, {}), order);
  });
}
