// SPDX-License-Identifier: GPL-3.0-or-later

import 'annotation_id.dart';
import 'annotation_json.dart';

typedef OutlineTarget = ({int page, double? x, double? y});

/// An outline entry identified for the lifetime of an editing session.
final class OutlineItem {
  OutlineItem({
    required this.id,
    required this.title,
    this.target,
    this.open,
    List<OutlineItem> children = const [],
  }) : children = List.unmodifiable(children);

  static String newId() => AnnotationId.generate();

  final String id;
  final String title;

  /// Null preserves the destination of a source entry.
  final OutlineTarget? target;

  /// Null preserves the source's expansion state when it is unknown.
  final bool? open;
  final List<OutlineItem> children;

  @override
  bool operator ==(Object other) =>
      other is OutlineItem &&
      id == other.id &&
      title == other.title &&
      target == other.target &&
      open == other.open &&
      children.length == other.children.length &&
      children.indexed.every((entry) => entry.$2 == other.children[entry.$1]);

  @override
  int get hashCode =>
      Object.hash(id, title, target, open, Object.hashAll(children));

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'target': switch (target) {
      final target? => {'page': target.page, 'x': target.x, 'y': target.y},
      null => null,
    },
    'open': open,
    'children': [for (final child in children) child.toJson()],
  };

  factory OutlineItem.fromJson(Object? json) {
    final map = jsonMap(json, 'outline item');
    final id = jsonField<String>(map, 'id');
    if (id.isEmpty) throw const FormatException('Empty outline id');
    OutlineTarget? target;
    if (map['target'] case final value?) {
      final fields = jsonMap(value, 'outline target');
      final page = jsonField<int>(fields, 'page');
      if (page < 0) throw const FormatException('Invalid outline page');
      double? coordinate(String key) {
        if (fields[key] == null) return null;
        final number = jsonNumber(fields[key], key);
        if (!number.isFinite) throw FormatException('Invalid outline $key');
        return number;
      }

      target = (page: page, x: coordinate('x'), y: coordinate('y'));
    }
    return OutlineItem(
      id: id,
      title: jsonField<String>(map, 'title'),
      target: target,
      open: jsonField<bool?>(map, 'open'),
      children: [
        for (final child in jsonField<List<Object?>>(map, 'children'))
          OutlineItem.fromJson(child),
      ],
    );
  }
}

/// The paths that identify these entries after the tree is written.
Map<String, String> savedOutlineIds(List<OutlineItem> tree) {
  final paths = <String, String>{};
  void visit(List<OutlineItem> items, String prefix) {
    for (final (index, item) in items.indexed) {
      final path = '$prefix$index';
      paths[item.id] = path;
      visit(item.children, '$path.');
    }
  }

  visit(tree, '');
  return paths;
}

/// [items] with every destination page shifted by [shift], at every depth.
/// An entry whose page [shift] removes keeps its title and has no target.
List<OutlineItem> shiftOutline(
  List<OutlineItem> items,
  int? Function(int page) shift,
) {
  OutlineTarget? target(OutlineTarget? old) {
    if (old == null) return null;
    final page = shift(old.page);
    return page == null ? null : (page: page, x: old.x, y: old.y);
  }

  return [
    for (final item in items)
      OutlineItem(
        id: item.id,
        title: item.title,
        target: target(item.target),
        open: item.open,
        children: shiftOutline(item.children, shift),
      ),
  ];
}

/// Rewrites session ids for replay against a saved file. Share [freshId]
/// across snapshots that must agree on the ids of entries absent on disk.
List<OutlineItem> rewriteOutlineIds(
  List<OutlineItem> tree,
  Map<String, String> paths, {
  String Function(String)? freshId,
}) {
  final generated = <String, String>{};
  OutlineItem rewrite(OutlineItem item) => OutlineItem(
    id:
        paths[item.id] ??
        generated.putIfAbsent(
          item.id,
          () => freshId?.call(item.id) ?? OutlineItem.newId(),
        ),
    title: item.title,
    target: item.target,
    open: item.open,
    children: item.children.map(rewrite).toList(),
  );
  return tree.map(rewrite).toList();
}

/// Removes sections and retargets destinations after deleting pages
/// (ADR-0026 §6). Entries are visited in outline order, including children.
List<OutlineItem> outlineAfterPageRemoval(
  List<OutlineItem> items,
  int pageCount,
  int? Function(int page) shift,
) {
  int? nextTargetPage;
  List<OutlineItem> visit(List<OutlineItem> items) {
    final kept = <OutlineItem>[];
    for (final item in items.reversed) {
      final children = visit(item.children);
      final old = item.target;
      OutlineTarget? target;
      if (old != null) {
        final page = shift(old.page);
        if (page != null) {
          target = (page: page, x: old.x, y: old.y);
        } else {
          var next = old.page + 1;
          while (next < pageCount && shift(next) == null) {
            next++;
          }
          target =
              next < pageCount &&
                  (nextTargetPage == null || nextTargetPage! > next)
              ? (page: shift(next)!, x: null, y: null)
              : children.firstOrNull?.target;
        }
        nextTargetPage = old.page;
        if (target == null && children.isEmpty) continue;
      }
      kept.add(
        OutlineItem(
          id: item.id,
          title: item.title,
          target: target,
          open: item.open,
          children: children,
        ),
      );
    }
    return kept.reversed.toList();
  }

  return visit(items);
}
