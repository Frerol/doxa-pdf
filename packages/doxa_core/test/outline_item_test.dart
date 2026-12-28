// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

void main() {
  test('FR-BOOK-003 outline commands round trip inside a group and invert', () {
    final item = OutlineItem(
      id: '0',
      title: 'Part',
      open: true,
      target: (page: 3, x: null, y: 42),
      children: [OutlineItem(id: '0.0', title: 'Section')],
    );
    final command = SetOutline(before: [item], after: []);
    final group = CommandGroup([command]);
    final decoded = AnnotationCommand.fromJson(
      jsonDecode(jsonEncode(group.toJson())),
    ) as CommandGroup;
    final step = decoded.commands.single as SetOutline;
    expect(step.before, [item]);
    expect(step.before.single.hashCode, item.hashCode);
    expect((decoded.inverse().commands.single as SetOutline).after, [item]);
    expect(step.pageIndexes, isEmpty);
    expect(lockedEdits(decoded), isEmpty);
    final store = AnnotationStore();
    store.apply(decoded);
    expect(store.snapshot(), isEmpty);
    expect(
      () => OutlineItem.fromJson({...item.toJson(), 'open': 1}),
      throwsFormatException,
    );
    expect(
      () => OutlineItem.fromJson({
        ...item.toJson(),
        'target': {'page': -1},
      }),
      throwsFormatException,
    );
  });

  test(
    'FR-BOOK-003 rebases moved and added entries without reusing deleted paths',
    () {
      final deleted = OutlineItem(id: '0', title: 'Deleted');
      final moved = OutlineItem(id: '0.0', title: 'Moved');
      final added = OutlineItem(
        id: OutlineItem.newId(),
        title: 'Added',
        children: [moved],
      );
      final retained = OutlineItem(id: '1', title: 'Retained');
      final paths = savedOutlineIds([retained, added]);
      expect(paths, {'1': '0', added.id: '1', '0.0': '1.0'});
      final restored = rewriteOutlineIds([
        deleted,
        moved,
        added,
        retained,
      ], paths);
      expect(restored.first.id, isNot(matches(RegExp(r'^\d+(\.\d+)*$'))));
      expect(restored.first.title, deleted.title);
      expect(restored[1].id, '1.0');
      expect(restored[2].id, '1');
      expect(restored[2].children.single.id, '1.0');
      expect(restored.last.id, '0');
    },
  );
}
