// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

void main() {
  final removal = RemoveOriginalPages(
    indexes: [7, 2, 3, 2],
    copyId: 'copy-1',
    bookmarks: [
      (pageIndex: 2, name: 'Review', created: DateTime.utc(2026, 12, 28)),
      (pageIndex: 7, name: null, created: DateTime.utc(2026, 12, 27)),
    ],
  );

  test(
    'FR-UTIL-002 maps original indexes through grouped removal and undo',
    () {
      final group = CommandGroup([removal]);
      final undo = group.inverse();
      expect(removal.indexes, [2, 3, 7]);
      expect(movesPages(group), isTrue);
      expect(movesPages(undo), isTrue);
      expect(List.generate(10, (page) => shiftPage(group, page)), [
        0,
        1,
        null,
        null,
        2,
        3,
        4,
        null,
        5,
        6,
      ]);
      expect(List.generate(7, (page) => shiftPage(undo, page)), [
        0,
        1,
        4,
        5,
        6,
        8,
        9,
      ]);
      for (final command in [group, undo]) {
        final decoded = AnnotationCommand.fromJson(
          jsonDecode(jsonEncode(command.toJson())),
        );
        final step = commandSteps(decoded).single as OriginalPageCommand;
        expect(step.runtimeType, commandSteps(command).single.runtimeType);
        expect(step.indexes, removal.indexes);
        expect(step.copyId, removal.copyId);
        expect(step.bookmarks, removal.bookmarks);
      }
    },
  );

  TextNote note(String id, int page) => TextNote.fromRect(
    id: id,
    pageIndex: page,
    rect: const PdfRect(10, 10, 20, 20),
    contents: id,
    byDoxa: true,
  );

  test(
    'FR-UTIL-002 restores removed objects in drawing order for earlier undo',
    () {
      final first = note('first', 2);
      final second = note('second', 2);
      final survivor = note('page8-annot5', 8);
      final store = AnnotationStore([first, survivor]);
      final history = AnnotationHistory();
      final add = AddAnnotations([second]);
      store.apply(add);
      history.record(add);
      final before = store.snapshot();

      store.apply(removal);
      history.record(removal);
      expect(store.page(2), isEmpty);
      expect(store.page(5).values.single.id, 'page5-annot5');

      store.apply(history.undo()!);
      expect(store.snapshot(), before);
      expect(store.page(2).values, [same(first), same(second)]);
      store.apply(history.undo()!);
      expect(store.page(2).values, [same(first)]);
      store.apply(history.redo()!);
      store.apply(history.redo()!);
      expect(store.page(2), isEmpty);

      final recovered = AnnotationStore(store.page(5).values);
      recovered.apply(removal.inverse());
      expect(recovered.pageIndexes, [8]);
    },
  );

  test('FR-UTIL-002 rolls back a failed group and its removed annotations', () {
    final first = note('first', 2);
    final store = AnnotationStore([first]);
    final failing = DeleteAnnotations([note('missing', 0)]);
    expect(
      () => store.apply(CommandGroup([removal, failing])),
      throwsStateError,
    );
    expect(store.page(2).values, [same(first)]);

    store.apply(removal);
    expect(
      () => store.apply(
        CommandGroup([
          removal.inverse(),
          DeleteAnnotations([first]),
          failing,
        ]),
      ),
      throwsStateError,
    );
    expect(store.pageIndexes, isEmpty);
    store.apply(removal.inverse());
    expect(store.page(2).values, [same(first)]);
  });

  test('FR-UTIL-002 transforms outline sections in depth-first order', () {
    OutlineItem item(
      String id, [
      int? page,
      List<OutlineItem> children = const [],
    ]) => OutlineItem(
      id: id,
      title: id,
      target: page == null ? null : (page: page, x: 7, y: 8),
      children: children,
    );
    final remove = RemoveOriginalPages(
      indexes: [0, 1, 3, 7, 8],
      copyId: 'outline',
    );
    final result = outlineAfterPageRemoval(
      [
        item('consecutive', 0),
        item('no target'),
        item('moves to next page', 1),
        item('inherits child', 3, [
          item('removed child', 3),
          item('at next page', 4),
        ]),
        item('last survivor', 6),
        item('trailing section', 7),
        item('retains targetless child', 8, [item('grouping entry')]),
      ],
      9,
      remove.shiftPage,
    );
    expect(result, [
      item('no target'),
      OutlineItem(
        id: 'moves to next page',
        title: 'moves to next page',
        target: (page: 0, x: null, y: null),
      ),
      item('inherits child', 1, [item('at next page', 1)]),
      item('last survivor', 3),
      item('retains targetless child', null, [item('grouping entry')]),
    ]);
  });
}
