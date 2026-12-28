// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

void main() {
  final rotation = RotatePages(before: {4: 270, 1: 0}, after: {4: 0, 1: 90});

  test('FR-UTIL-002 a rotation keeps page numbers and annotations, and '
      'survives the journal with its inverse', () {
    final note = TextNote.fromRect(
      id: 'note',
      pageIndex: 1,
      rect: const PdfRect(10, 10, 20, 20),
      contents: 'text',
      byDoxa: true,
    );
    final store = AnnotationStore([note]);
    final before = store.snapshot();
    for (final command in [
      rotation,
      rotation.inverse(),
      CommandGroup([rotation]),
    ]) {
      store.apply(command);
      expect(store.snapshot(), before);
      expect(changesPages(command), isTrue);
      expect(movesPages(command), isFalse);
      expect(shiftPage(command, 4), 4);
      final decoded = AnnotationCommand.fromJson(
        jsonDecode(jsonEncode(command.toJson())),
      );
      expect(decoded.toJson(), command.toJson());
    }
    expect(rotation.inverse().after, rotation.before);
  });

  test('FR-UTIL-002 invalid rotations are refused, also from the journal', () {
    for (final (before, after) in [
      (<int, int>{}, <int, int>{}),
      ({1: 0}, {2: 90}),
      ({1: 0}, {1: 45}),
      ({1: 0}, {1: 360}),
      ({-1: 0}, {-1: 90}),
    ]) {
      expect(
        () => RotatePages(before: before, after: after),
        throwsArgumentError,
      );
    }
    expect(
      () => AnnotationCommand.fromJson({
        'type': 'rotatePages',
        'before': [
          [1, 0],
        ],
        'after': [
          [1, 'x'],
        ],
      }),
      throwsFormatException,
    );
  });
}
