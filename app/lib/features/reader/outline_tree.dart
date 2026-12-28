// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';

/// The outline of a file as editable entries, each identified by its path,
/// and where each entry leads.
({List<OutlineItem> items, Map<String, LinkTarget> links}) outlineItems(
  List<OutlineNode> nodes,
) {
  final links = <String, LinkTarget>{};
  List<OutlineItem> visit(List<OutlineNode> nodes, String prefix) => [
    for (final (index, node) in nodes.indexed)
      () {
        final id = '$prefix$index';
        final target = node.target;
        if (target != null) links[id] = target;
        return OutlineItem(
          id: id,
          title: node.title,
          target: switch (target) {
            GoToTarget(:final destination) => (
              page: destination.pageIndex,
              x: destination.x,
              y: destination.y,
            ),
            _ => null,
          },
          children: visit(node.children, '$id.'),
        );
      }(),
  ];

  return (items: List.unmodifiable(visit(nodes, '')), links: links);
}

/// Where a moved entry lands, relative to the entry it is dropped on.
enum OutlineDrop { before, after, firstInside, lastInside }

/// [item] and everything below it.
Iterable<OutlineItem> outlineBranch(OutlineItem item) sync* {
  yield item;
  for (final child in item.children) {
    yield* outlineBranch(child);
  }
}

OutlineItem _with(
  OutlineItem item, {
  String? title,
  OutlineTarget? target,
  List<OutlineItem>? children,
}) => OutlineItem(
  id: item.id,
  title: title ?? item.title,
  target: target ?? item.target,
  open: item.open,
  children: children ?? item.children,
);

/// [tree] with the entry [id] replaced by what [change] makes of it.
List<OutlineItem> _replace(
  List<OutlineItem> tree,
  String id,
  List<OutlineItem> Function(OutlineItem) change,
) => [
  for (final item in tree)
    if (item.id == id)
      ...change(item)
    else
      _with(item, children: _replace(item.children, id, change)),
];

/// [tree] with another title or target on the entry [id].
List<OutlineItem> editOutlineItem(
  List<OutlineItem> tree,
  String id, {
  String? title,
  OutlineTarget? target,
}) => _replace(tree, id, (item) => [_with(item, title: title, target: target)]);

/// [tree] without the entry [id] and what is below it.
List<OutlineItem> removeOutlineItem(List<OutlineItem> tree, String id) =>
    _replace(tree, id, (_) => const []);

/// [tree] with the entry [id], and what is below it, moved to [drop] of
/// [target]. The same tree when it cannot go there: an entry does not fit
/// inside itself.
List<OutlineItem> moveOutlineItem(
  List<OutlineItem> tree,
  String id,
  String target,
  OutlineDrop drop,
) {
  final moved = tree.expand(outlineBranch).where((i) => i.id == id).firstOrNull;
  if (moved == null || outlineBranch(moved).any((i) => i.id == target)) {
    return tree;
  }
  return _replace(
    removeOutlineItem(tree, id),
    target,
    (item) => switch (drop) {
      OutlineDrop.before => [moved, item],
      OutlineDrop.after => [item, moved],
      OutlineDrop.firstInside => [
        _with(item, children: [moved, ...item.children]),
      ],
      OutlineDrop.lastInside => [
        _with(item, children: [...item.children, moved]),
      ],
    },
  );
}

/// [tree] with [added] at the top level, after the last entry that starts
/// on its page or before it.
List<OutlineItem> addOutlineItem(List<OutlineItem> tree, OutlineItem added) {
  final page = added.target?.page ?? 0;
  final index =
      tree.lastIndexWhere((item) {
        final other = item.target?.page;
        return other != null && other <= page;
      }) +
      1;
  return [...tree.take(index), added, ...tree.skip(index)];
}
