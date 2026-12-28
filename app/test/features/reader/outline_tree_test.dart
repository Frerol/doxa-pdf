// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_pdf/features/reader/outline_tree.dart';
import 'package:flutter_test/flutter_test.dart';

OutlineItem _item(
  String id,
  int page, [
  List<OutlineItem> children = const [],
]) => OutlineItem(
  id: id,
  title: id,
  target: (page: page, x: null, y: null),
  children: children,
);

/// The tree as text: `a(b c) d`.
String _shape(List<OutlineItem> tree) => tree
    .map((i) => i.children.isEmpty ? i.id : '${i.id}(${_shape(i.children)})')
    .join(' ');

void main() {
  final tree = [
    _item('a', 0, [_item('b', 1), _item('c', 2)]),
    _item('d', 5),
  ];

  test('FR-BOOK-003 a moved entry takes its branch along and lands where it '
      'was dropped', () {
    String move(String id, String target, OutlineDrop drop) =>
        _shape(moveOutlineItem(tree, id, target, drop));
    expect(move('a', 'd', OutlineDrop.after), 'd a(b c)');
    expect(move('d', 'a', OutlineDrop.before), 'd a(b c)');
    expect(move('d', 'a', OutlineDrop.firstInside), 'a(d b c)');
    expect(move('d', 'a', OutlineDrop.lastInside), 'a(b c d)');
    expect(move('a', 'd', OutlineDrop.lastInside), 'd(a(b c))');
    expect(move('c', 'b', OutlineDrop.before), 'a(c b) d');
    expect(move('b', 'd', OutlineDrop.after), 'a(c) d b');
  });

  test('FR-BOOK-003 an entry cannot go inside itself', () {
    for (final target in ['a', 'b']) {
      expect(
        _shape(moveOutlineItem(tree, 'a', target, OutlineDrop.lastInside)),
        'a(b c) d',
      );
    }
  });

  test('FR-BOOK-003 a new entry goes after those of its page or before', () {
    String add(int page) => _shape(addOutlineItem(tree, _item('new', page)));
    expect(add(0), 'a(b c) new d');
    expect(add(5), 'a(b c) d new');
    expect(_shape(addOutlineItem([_item('d', 5)], _item('new', 1))), 'new d');
  });
}
