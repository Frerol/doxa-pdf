// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'annotation.dart';
import 'annotation_json.dart';
import 'geometry.dart';
import 'note_page.dart';
import 'outline_item.dart';

/// The annotations of one document in memory, one `Map<id, Annotation>`
/// per page. The app draws from it and the tests check it; commands change
/// it through [apply].
final class AnnotationStore {
  AnnotationStore([Iterable<Annotation> annotations = const []]) {
    for (final a in annotations) {
      final page = _pages.putIfAbsent(a.pageIndex, () => {});
      if (page.containsKey(a.id)) {
        throw ArgumentError.value(a.id, 'annotations', 'Duplicate id');
      }
      page[a.id] = a;
    }
  }

  final Map<int, Map<String, Annotation>> _pages = {};

  final _removed = <String, Map<int, Map<String, Annotation>>>{};

  /// Releases annotations retained for a copy that has left undo history
  /// and is no longer needed for restoration.
  void forgetRemovedPages(String copyId) => _removed.remove(copyId);

  /// The annotations of page [pageIndex] by id; empty for a page without
  /// any. The map is read-only.
  Map<String, Annotation> page(int pageIndex) =>
      Map.unmodifiable(_pages[pageIndex] ?? const {});

  /// The pages that have at least one annotation, in no set order.
  Iterable<int> get pageIndexes => _pages.keys;

  /// A copy of every page's annotations, for comparing states.
  Map<int, Map<String, Annotation>> snapshot() => {
    for (final MapEntry(:key, :value) in _pages.entries) key: {...value},
  };

  /// Applies [command], all or nothing: if any step does not match what
  /// the store holds, a [StateError] is thrown and the store is unchanged.
  void apply(AnnotationCommand command) {
    switch (command) {
      case SetOutline() || RotatePages():
        break;
      case CommandGroup(:final commands):
        // A page command moves the annotations of any page.
        final all = movesPages(command);
        final before = {
          for (final page in all ? _pages.keys : command.pageIndexes)
            page: _pages[page] == null ? null : {..._pages[page]!},
        };
        final removed = all ? {..._removed} : null;
        try {
          for (final c in commands) {
            apply(c);
          }
        } catch (_) {
          if (removed != null) {
            _pages.clear();
            _removed
              ..clear()
              ..addAll(removed);
          }
          for (final MapEntry(:key, :value) in before.entries) {
            if (value == null) {
              _pages.remove(key);
            } else {
              _pages[key] = value;
            }
          }
          rethrow;
        }
      case ReorderAnnotations(:final pageIndex, :final before, :final after):
        final page = _pages[pageIndex] ?? const <String, Annotation>{};
        final owned = {
          for (final a in page.values)
            if (a.byDoxa) a.id,
        };
        if (owned.length != before.length || !owned.containsAll(before)) {
          throw StateError(
            'Annotation ids differ from the order for page $pageIndex',
          );
        }
        if (page.isEmpty) return;
        _pages[pageIndex] = {
          for (final a in page.values)
            if (!a.byDoxa) a.id: a,
          for (final id in after) id: page[id]!,
        };
      case InsertPages():
        _shiftPages(command.shiftPage);
      case RemovePages():
        final end = command.index + command.pages.length;
        for (final page in _pages.keys) {
          if (page >= command.index && page < end && _pages[page]!.isNotEmpty) {
            throw StateError('Page $page still has annotations');
          }
        }
        _shiftPages(command.shiftPage);
      case RemoveOriginalPages():
        final removed = {
          for (final page in command.indexes) page: ?_pages[page],
        };
        _shiftPages(command.shiftPage);
        _removed[command.copyId] = removed;
      case RestoreOriginalPages():
        _shiftPages(command.shiftPage);
        if (_removed.remove(command.copyId) case final removed?) {
          for (final MapEntry(:key, :value) in removed.entries) {
            _pages[key] = {...value};
          }
        }
      case _ChangeCommand():
        _applyChanges(command._changes);
    }
  }

  void _shiftPages(int? Function(int page) shift) {
    final moved = <int, Map<String, Annotation>>{};
    for (final MapEntry(key: page, value: annotations) in _pages.entries) {
      final newPage = shift(page);
      if (newPage == null || annotations.isEmpty) continue;
      final target = moved.putIfAbsent(newPage, () => {});
      for (final annotation in annotations.values) {
        final shifted = page == newPage
            ? annotation
            : onPage(annotation, newPage);
        if (target.containsKey(shifted.id)) {
          throw StateError('Duplicate annotation id ${shifted.id}');
        }
        target[shifted.id] = shifted;
      }
    }
    _pages
      ..clear()
      ..addAll(moved);
  }

  void _applyChanges(List<_Change> changes) {
    // Check every change against the state the earlier ones leave, before
    // touching the store.
    final pending = <(int, String), Annotation?>{};
    for (final change in changes) {
      final key = (change.pageIndex, change.id);
      final current = pending.containsKey(key)
          ? pending[key]
          : _pages[change.pageIndex]?[change.id];
      if (current != change.before) {
        throw StateError(
          current == null
              ? 'Annotation ${change.id} is not on page ${change.pageIndex}'
              : change.before == null
              ? 'Annotation ${change.id} already exists'
              : 'Annotation ${change.id} differs from the command',
        );
      }
      pending[key] = change.after;
    }
    for (final MapEntry(key: (pageIndex, id), :value) in pending.entries) {
      if (value == null) {
        final page = _pages[pageIndex];
        page?.remove(id);
        if (page != null && page.isEmpty) _pages.remove(pageIndex);
      } else {
        _pages.putIfAbsent(pageIndex, () => {})[id] = value;
      }
    }
  }
}

/// A change to a document's annotations (`docs/plan/03-architecture.md`
/// §5): small, serialisable and invertible. The undo history, the crash
/// journal and the engine sync all use the same command objects.
///
/// A command holds the annotations as they are before and after it, so it
/// applies only to the state it was made from, and [inverse] restores that
/// state exactly.
sealed class AnnotationCommand {
  const AnnotationCommand();

  /// The command that undoes this one.
  AnnotationCommand inverse();

  /// The pages whose annotations this command changes.
  Set<int> get pageIndexes;

  /// JSON values only, read back by [AnnotationCommand.fromJson].
  Map<String, Object?> toJson();

  /// Throws a [FormatException] for JSON that is not a command.
  static AnnotationCommand fromJson(Object? json) {
    final map = jsonMap(json, 'command');
    final type = jsonField<String>(map, 'type');
    List<Annotation> annotations(String key) => [
      for (final a in jsonField<List<Object?>>(map, key))
        AnnotationJson.decode(a),
    ];
    try {
      return switch (type) {
        AddAnnotations._type => AddAnnotations(annotations('annotations')),
        DeleteAnnotations._type => DeleteAnnotations(
          annotations('annotations'),
        ),
        UpdateAnnotation._type => UpdateAnnotation(
          before: AnnotationJson.decode(map['before']),
          after: AnnotationJson.decode(map['after']),
        ),
        ReorderAnnotations._type => ReorderAnnotations(
          pageIndex: jsonField<int>(map, 'pageIndex'),
          before: _orderFromJson(map, 'before'),
          after: _orderFromJson(map, 'after'),
        ),
        MoveAnnotations._type => MoveAnnotations._(
          annotations('before'),
          annotations('after'),
          jsonNumber(map['dx'], 'dx'),
          jsonNumber(map['dy'], 'dy'),
        ),
        EraseStrokeSegments._type => EraseStrokeSegments([
          for (final e in jsonField<List<Object?>>(map, 'erasures'))
            _erasureFromJson(jsonMap(e, 'erasure')),
        ]),
        SetOutline._type => SetOutline(
          before: _decodeOutline(map, 'before'),
          after: _decodeOutline(map, 'after'),
        ),
        InsertPages._type => InsertPages(
          index: jsonField<int>(map, 'index'),
          pages: _pagesFromJson(map, 'pages'),
        ),
        RemovePages._type => RemovePages(
          index: jsonField<int>(map, 'index'),
          pages: _pagesFromJson(map, 'pages'),
        ),
        RotatePages._type => RotatePages(
          before: _rotationsFromJson(map, 'before'),
          after: _rotationsFromJson(map, 'after'),
        ),
        RemoveOriginalPages._type ||
        RestoreOriginalPages._type => _originalPagesFromJson(
          map,
          restore: type == RestoreOriginalPages._type,
        ),
        CommandGroup._type => CommandGroup([
          for (final c in jsonField<List<Object?>>(map, 'commands'))
            fromJson(c),
        ]),
        _ => throw FormatException('Unknown command type', type),
      };
    } on ArgumentError catch (e) {
      throw FormatException('Invalid command: ${e.message}', json);
    }
  }
}

/// The locked annotations [command] would change other than by their
/// flags (FR-ANNO-008): moved, resized, restyled, erased or deleted. Empty
/// when the command may run. Changing only the flags (unlocking) is
/// allowed, and so is the layer order.
List<Annotation> lockedEdits(AnnotationCommand command) => switch (command) {
  _ChangeCommand c => [
    for (final change in c._changes)
      if (change.before case final before?
          when before.isLocked && !_onlyFlags(before, change.after))
        before,
  ],
  CommandGroup g => [for (final c in g.commands) ...lockedEdits(c)],
  ReorderAnnotations() ||
  SetOutline() ||
  InsertPages() ||
  RemovePages() ||
  RotatePages() ||
  OriginalPageCommand() => const [],
};

/// Where a reader of [page] is after [shift]: on that page, or on the
/// nearest one before it that is still there, or on the first.
int nearestPage(int page, int? Function(int page) shift) {
  for (var at = page; at >= 0; at--) {
    if (shift(at) case final found?) return found;
  }
  return 0;
}

/// The commands of [command] that are not groups, in order.
Iterable<AnnotationCommand> commandSteps(AnnotationCommand command) =>
    switch (command) {
      CommandGroup(:final commands) => commands.expand(commandSteps),
      _ => [command],
    };

/// Whether [command] inserts or removes pages, so that page indexes differ
/// before and after it.
bool movesPages(AnnotationCommand command) => commandSteps(
  command,
).any((c) => c is InsertPages || c is RemovePages || c is OriginalPageCommand);

/// Whether [command] changes the pages themselves: their number, order or
/// rotation. What is kept of how pages look is stale after it.
bool changesPages(AnnotationCommand command) =>
    movesPages(command) || commandSteps(command).any((c) => c is RotatePages);

/// Where the old page [page] is after [command], or null if it is removed.
int? shiftPage(AnnotationCommand command, int page) {
  int? at = page;
  for (final step in commandSteps(command)) {
    if (at == null) return null;
    at = switch (step) {
      InsertPages() => step.shiftPage(at),
      RemovePages() => step.shiftPage(at),
      OriginalPageCommand() => step.shiftPage(at),
      _ => at,
    };
  }
  return at;
}

/// Whether [after] is [before] with other flags (and a new date).
bool _onlyFlags(Annotation before, Annotation? after) {
  if (after == null) return false;
  Map<String, Object?> bare(Annotation a) => AnnotationJson.encode(a)
    ..remove('flags')
    ..remove('modified');
  return jsonEncode(bare(before)) == jsonEncode(bare(after));
}

/// One annotation as it is before and after a command; null means absent.
final class _Change {
  _Change(this.before, this.after)
    : assert(before != null || after != null, 'A change changes something'),
      assert(
        before == null ||
            after == null ||
            (before.id == after.id && before.pageIndex == after.pageIndex),
        'A change keeps the id and the page',
      );

  final Annotation? before;
  final Annotation? after;

  String get id => (before ?? after)!.id;
  int get pageIndex => (before ?? after)!.pageIndex;
}

sealed class _ChangeCommand extends AnnotationCommand {
  const _ChangeCommand();

  List<_Change> get _changes;

  @override
  Set<int> get pageIndexes => {for (final c in _changes) c.pageIndex};
}

void _requireNotEmpty(List<Object?> list, String name) {
  if (list.isEmpty) throw ArgumentError.value(list, name, 'Must not be empty');
}

void _requireSameIdAndPage(Annotation before, Annotation after) {
  if (before.id != after.id || before.pageIndex != after.pageIndex) {
    throw ArgumentError('Before and after must share the id and the page');
  }
}

List<Map<String, Object?>> _encodeAll(List<Annotation> annotations) => [
  for (final a in annotations) AnnotationJson.encode(a),
];

/// Adds new annotations, on one page or several.
final class AddAnnotations extends _ChangeCommand {
  AddAnnotations(List<Annotation> annotations)
    : annotations = List.unmodifiable(annotations) {
    _requireNotEmpty(annotations, 'annotations');
  }

  static const _type = 'add';

  final List<Annotation> annotations;

  @override
  List<_Change> get _changes => [for (final a in annotations) _Change(null, a)];

  @override
  DeleteAnnotations inverse() => DeleteAnnotations(annotations);

  @override
  Map<String, Object?> toJson() => {
    'type': _type,
    'annotations': _encodeAll(annotations),
  };
}

/// Deletes annotations, keeping them whole so [inverse] can add them back.
final class DeleteAnnotations extends _ChangeCommand {
  DeleteAnnotations(List<Annotation> annotations)
    : annotations = List.unmodifiable(annotations) {
    _requireNotEmpty(annotations, 'annotations');
  }

  static const _type = 'delete';

  /// The annotations as they were when deleted.
  final List<Annotation> annotations;

  @override
  List<_Change> get _changes => [for (final a in annotations) _Change(a, null)];

  @override
  AddAnnotations inverse() => AddAnnotations(annotations);

  @override
  Map<String, Object?> toJson() => {
    'type': _type,
    'annotations': _encodeAll(annotations),
  };
}

/// Changes one annotation (colour, opacity, note, kind…) in place.
final class UpdateAnnotation extends _ChangeCommand {
  UpdateAnnotation({required this.before, required this.after}) {
    _requireSameIdAndPage(before, after);
  }

  static const _type = 'update';

  final Annotation before;
  final Annotation after;

  @override
  List<_Change> get _changes => [_Change(before, after)];

  @override
  UpdateAnnotation inverse() => UpdateAnnotation(before: after, after: before);

  @override
  Map<String, Object?> toJson() => {
    'type': _type,
    'before': AnnotationJson.encode(before),
    'after': AnnotationJson.encode(after),
  };
}

/// Changes the drawing order of all Doxa annotations on one page.
final class ReorderAnnotations extends AnnotationCommand {
  ReorderAnnotations({
    required this.pageIndex,
    required List<String> before,
    required List<String> after,
  }) : before = List.unmodifiable(before),
       after = List.unmodifiable(after) {
    final ids = before.toSet();
    if (pageIndex < 0 ||
        ids.length != before.length ||
        ids.length != after.toSet().length ||
        after.length != before.length ||
        !ids.containsAll(after)) {
      throw ArgumentError(
        'A reorder needs a page and two permutations of the same ids',
      );
    }
  }

  static const _type = 'reorder';

  final int pageIndex;
  final List<String> before;
  final List<String> after;

  @override
  Set<int> get pageIndexes => {pageIndex};

  @override
  ReorderAnnotations inverse() =>
      ReorderAnnotations(pageIndex: pageIndex, before: after, after: before);

  @override
  Map<String, Object?> toJson() => {
    'type': _type,
    'pageIndex': pageIndex,
    'before': before,
    'after': after,
  };
}

List<String> _orderFromJson(Map<String, Object?> map, String key) => [
  for (final id in jsonField<List<Object?>>(map, key))
    if (id is String)
      id
    else
      throw FormatException('Invalid annotation id', id),
];

List<NotePage> _pagesFromJson(Map<String, Object?> map, String key) => [
  for (final page in jsonField<List<Object?>>(map, key))
    _pageFromJson(jsonMap(page, 'note page')),
];

Map<String, Object?> _pageToJson(NotePage page) => {
  'width': page.width,
  'height': page.height,
  'style': page.style.name,
};

NotePage _pageFromJson(Map<String, Object?> map) {
  final styleName = jsonField<String>(map, 'style');
  final style = NotePageStyle.values.asNameMap()[styleName];
  if (style == null) {
    throw FormatException('Unknown note page style', styleName);
  }
  return NotePage(
    width: jsonNumber(map['width'], 'width'),
    height: jsonNumber(map['height'], 'height'),
    style: style,
  );
}

/// Inserts [pages] before the page that had [index]; the first new page
/// gets [index]. It changes no annotations directly, so its [pageIndexes]
/// is empty.
final class InsertPages extends AnnotationCommand {
  InsertPages({required this.index, required List<NotePage> pages})
    : pages = List.unmodifiable(pages) {
    if (index < 0) {
      throw ArgumentError.value(index, 'index', 'Must not be negative');
    }
    _requireNotEmpty(pages, 'pages');
  }

  static const _type = 'insertPages';

  final int index;
  final List<NotePage> pages;

  @override
  Set<int> get pageIndexes => const {};

  /// Where the old page [page] is after this insertion, or null if this
  /// removes it (never for an insertion).
  int? shiftPage(int page) => page >= index ? page + pages.length : page;

  @override
  RemovePages inverse() => RemovePages(index: index, pages: pages);

  @override
  Map<String, Object?> toJson() => {
    'type': _type,
    'index': index,
    'pages': [for (final page in pages) _pageToJson(page)],
  };
}

/// Removes [pages] starting at [index]; its inverse inserts them again.
/// It changes no annotations directly, so its [pageIndexes] is empty.
final class RemovePages extends AnnotationCommand {
  RemovePages({required this.index, required List<NotePage> pages})
    : pages = List.unmodifiable(pages) {
    if (index < 0) {
      throw ArgumentError.value(index, 'index', 'Must not be negative');
    }
    _requireNotEmpty(pages, 'pages');
  }

  static const _type = 'removePages';

  final int index;
  final List<NotePage> pages;

  @override
  Set<int> get pageIndexes => const {};

  /// Where the old page [page] is after this removal, or null if this
  /// removes it.
  int? shiftPage(int page) {
    if (page < index) return page;
    if (page < index + pages.length) return null;
    return page - pages.length;
  }

  @override
  InsertPages inverse() => InsertPages(index: index, pages: pages);

  @override
  Map<String, Object?> toJson() => {
    'type': _type,
    'index': index,
    'pages': [for (final page in pages) _pageToJson(page)],
  };
}

/// Turns pages (FR-UTIL-002). [before] and [after] give the clockwise
/// rotation in degrees of the same pages, by index. They are absolute, so
/// that applying a command again from the journal turns nothing twice.
final class RotatePages extends AnnotationCommand {
  RotatePages({required Map<int, int> before, required Map<int, int> after})
    : before = Map.unmodifiable(before),
      after = Map.unmodifiable(after) {
    if (before.isEmpty ||
        before.length != after.length ||
        !before.keys.every(after.containsKey) ||
        before.keys.any((page) => page < 0) ||
        before.values.followedBy(after.values).any((r) => !_isRotation(r))) {
      throw ArgumentError('Invalid pages or rotations');
    }
  }

  static const _type = 'rotatePages';

  static bool _isRotation(int degrees) =>
      degrees >= 0 && degrees < 360 && degrees % 90 == 0;

  final Map<int, int> before;
  final Map<int, int> after;

  @override
  Set<int> get pageIndexes => after.keys.toSet();

  @override
  RotatePages inverse() => RotatePages(before: after, after: before);

  @override
  Map<String, Object?> toJson() => {
    'type': _type,
    'before': _rotationsToJson(before),
    'after': _rotationsToJson(after),
  };
}

List<List<int>> _rotationsToJson(Map<int, int> rotations) => [
  for (final MapEntry(:key, :value) in rotations.entries) [key, value],
];

Map<int, int> _rotationsFromJson(Map<String, Object?> map, String key) {
  final rotations = <int, int>{};
  for (final entry in jsonField<List<Object?>>(map, key)) {
    if (entry case [final int page, final int degrees]) {
      rotations[page] = degrees;
    } else {
      throw FormatException('Invalid page rotation', entry);
    }
  }
  return rotations;
}

/// A bookmark belonging to a removed page, in the original numbering.
typedef RemovedPageBookmark = ({int pageIndex, String? name, DateTime created});

/// Removes or restores original pages using a full document copy (ADR-0026).
sealed class OriginalPageCommand extends AnnotationCommand {
  OriginalPageCommand({
    required Iterable<int> indexes,
    required this.copyId,
    required Iterable<RemovedPageBookmark> bookmarks,
  }) : indexes = List.unmodifiable(indexes.toSet().toList()..sort()),
       bookmarks = List.unmodifiable(bookmarks) {
    if (this.indexes.isEmpty ||
        this.indexes.first < 0 ||
        copyId.isEmpty ||
        this.bookmarks.any((b) => !this.indexes.contains(b.pageIndex))) {
      throw ArgumentError('Invalid original pages, copy id or bookmarks');
    }
  }

  final List<int> indexes;
  final String copyId;
  final List<RemovedPageBookmark> bookmarks;

  @override
  Set<int> get pageIndexes => indexes.toSet();

  int? shiftPage(int page);

  @override
  Map<String, Object?> toJson() => {
    'type': this is RemoveOriginalPages
        ? RemoveOriginalPages._type
        : RestoreOriginalPages._type,
    'indexes': indexes,
    'copyId': copyId,
    'bookmarks': [
      for (final bookmark in bookmarks)
        {
          'pageIndex': bookmark.pageIndex,
          'name': bookmark.name,
          'created': bookmark.created.toIso8601String(),
        },
    ],
  };
}

final class RemoveOriginalPages extends OriginalPageCommand {
  RemoveOriginalPages({
    required super.indexes,
    required super.copyId,
    super.bookmarks = const [],
  });

  static const _type = 'removeOriginalPages';

  @override
  int? shiftPage(int page) {
    var low = 0;
    var high = indexes.length;
    while (low < high) {
      final middle = low + (high - low) ~/ 2;
      final removed = indexes[middle];
      if (removed == page) return null;
      if (removed < page) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return page - low;
  }

  @override
  RestoreOriginalPages inverse() => RestoreOriginalPages(
    indexes: indexes,
    copyId: copyId,
    bookmarks: bookmarks,
  );
}

final class RestoreOriginalPages extends OriginalPageCommand {
  RestoreOriginalPages({
    required super.indexes,
    required super.copyId,
    super.bookmarks = const [],
  });

  static const _type = 'restoreOriginalPages';

  @override
  int shiftPage(int page) {
    for (final restored in indexes) {
      if (restored > page) break;
      page++;
    }
    return page;
  }

  @override
  RemoveOriginalPages inverse() => RemoveOriginalPages(
    indexes: indexes,
    copyId: copyId,
    bookmarks: bookmarks,
  );
}

OriginalPageCommand _originalPagesFromJson(
  Map<String, Object?> map, {
  required bool restore,
}) {
  final copyId = jsonField<String>(map, 'copyId');
  final indexes = [
    for (final index in jsonField<List<Object?>>(map, 'indexes'))
      if (index is int)
        index
      else
        throw FormatException('Invalid page index', index),
  ];
  final bookmarks = [
    for (final value in jsonField<List<Object?>>(map, 'bookmarks'))
      _removedBookmarkFromJson(jsonMap(value, 'bookmark')),
  ];
  return restore
      ? RestoreOriginalPages(
          indexes: indexes,
          copyId: copyId,
          bookmarks: bookmarks,
        )
      : RemoveOriginalPages(
          indexes: indexes,
          copyId: copyId,
          bookmarks: bookmarks,
        );
}

RemovedPageBookmark _removedBookmarkFromJson(Map<String, Object?> map) => (
  pageIndex: jsonField<int>(map, 'pageIndex'),
  name: jsonField<String?>(map, 'name'),
  created: DateTime.parse(jsonField<String>(map, 'created')),
);

/// Moves each selected block one step towards the top of [order].
List<String> bringAnnotationsForward(List<String> order, Set<String> selected) {
  final result = order.toList();
  for (var i = result.length - 2; i >= 0; i--) {
    final id = result[i];
    final above = result[i + 1];
    if (selected.contains(id) && !selected.contains(above)) {
      result[i] = above;
      result[i + 1] = id;
    }
  }
  return result;
}

/// Moves each selected block one step towards the bottom of [order].
List<String> sendAnnotationsBack(List<String> order, Set<String> selected) =>
    bringAnnotationsForward(
      order.reversed.toList(),
      selected,
    ).reversed.toList();

/// Moves annotations of a page by ([dx], [dy]) in PDF user space, as a
/// lasso move does (FR-INK-011).
///
/// It keeps both [before] and [after], because adding the offset and then
/// subtracting it does not always give back the same doubles. [dx] and
/// [dy] tell the engine that this is a translation, so it can move an
/// appearance stream and geometry this model does not hold (the `/L` of a
/// line, the `/Vertices` of a polygon) instead of rebuilding them.
final class MoveAnnotations extends _ChangeCommand {
  /// Moves [annotations], as they are now, by ([dx], [dy]).
  factory MoveAnnotations(
    List<Annotation> annotations, {
    required double dx,
    required double dy,
  }) => MoveAnnotations._(
    annotations,
    [for (final a in annotations) translateAnnotation(a, dx, dy)],
    dx,
    dy,
  );

  MoveAnnotations._(
    List<Annotation> before,
    List<Annotation> after,
    this.dx,
    this.dy,
  ) : before = List.unmodifiable(before),
      after = List.unmodifiable(after) {
    _requireNotEmpty(before, 'before');
    if (before.length != after.length) {
      throw ArgumentError('Before and after must have the same length');
    }
    for (var i = 0; i < before.length; i++) {
      _requireSameIdAndPage(before[i], after[i]);
    }
  }

  static const _type = 'move';

  final List<Annotation> before;
  final List<Annotation> after;
  final double dx;
  final double dy;

  @override
  List<_Change> get _changes => [
    for (var i = 0; i < before.length; i++) _Change(before[i], after[i]),
  ];

  @override
  MoveAnnotations inverse() => MoveAnnotations._(after, before, -dx, -dy);

  @override
  Map<String, Object?> toJson() => {
    'type': _type,
    'before': _encodeAll(before),
    'after': _encodeAll(after),
    'dx': dx,
    'dy': dy,
  };
}

/// [annotation] moved by ([dx], [dy]): its `/Rect` and the geometry this
/// model holds (quads, ink points).
Annotation translateAnnotation(Annotation annotation, double dx, double dy) {
  PdfPoint p(PdfPoint p) => PdfPoint(p.x + dx, p.y + dy);
  final r = annotation.rect;
  final rect = PdfRect(r.left + dx, r.bottom + dy, r.right + dx, r.top + dy);
  return switch (annotation) {
    TextMarkup a => TextMarkup(
      id: a.id,
      pageIndex: a.pageIndex,
      rect: rect,
      kind: a.kind,
      quads: [
        for (final q in a.quads) PdfQuad(p(q.p1), p(q.p2), p(q.p3), p(q.p4)),
      ],
      text: a.text,
      area: a.area,
      lineStyle: a.lineStyle,
      lineWeight: a.lineWeight,
      color: a.color,
      opacity: a.opacity,
      author: a.author,
      contents: a.contents,
      modified: a.modified,
      flags: a.flags,
      byDoxa: a.byDoxa,
    ),
    InkAnnotation a => InkAnnotation(
      id: a.id,
      pageIndex: a.pageIndex,
      rect: rect,
      strokes: [
        for (final s in a.strokes)
          InkStroke([for (final q in s.points) p(q)], pressures: s.pressures),
      ],
      width: a.width,
      tool: a.tool,
      shape: a.shape,
      arrowTip: a.arrowTip,
      bothEnds: a.bothEnds,
      fill: a.fill,
      lineStyle: a.lineStyle,
      color: a.color,
      opacity: a.opacity,
      author: a.author,
      contents: a.contents,
      modified: a.modified,
      flags: a.flags,
      byDoxa: a.byDoxa,
    ),
    TextNote a => TextNote.fromRect(
      id: a.id,
      pageIndex: a.pageIndex,
      rect: rect,
      color: a.color,
      opacity: a.opacity,
      author: a.author,
      contents: a.contents,
      modified: a.modified,
      flags: a.flags,
      byDoxa: a.byDoxa,
    ),
    ShapeAnnotation a => a.copyWith(rect: rect),
    StampAnnotation a => a.copyWith(rect: rect),
    TextBoxAnnotation a => a.copyWith(rect: rect),
    OtherAnnotation a => OtherAnnotation(
      id: a.id,
      pageIndex: a.pageIndex,
      rect: rect,
      subtype: a.subtype,
      color: a.color,
      opacity: a.opacity,
      author: a.author,
      contents: a.contents,
      modified: a.modified,
      flags: a.flags,
      byDoxa: a.byDoxa,
    ),
  };
}

/// What the partial eraser did to one Ink annotation (FR-INK-005).
final class StrokeErasure {
  /// [before] is the whole annotation, which keeps the removed points.
  /// [after] holds the strokes that are left, split where the eraser cut
  /// them, or is null where nothing is left and the annotation goes.
  /// One of the two may be null in an [EraseStrokeSegments.inverse].
  StrokeErasure({required this.before, required this.after}) {
    if (before == null && after == null) {
      throw ArgumentError('An erasure needs a before or an after');
    }
    if (before != null && after != null) {
      _requireSameIdAndPage(before!, after!);
    }
  }

  final InkAnnotation? before;
  final InkAnnotation? after;

  StrokeErasure get _inverse => StrokeErasure(before: after, after: before);
}

StrokeErasure _erasureFromJson(Map<String, Object?> map) {
  InkAnnotation? ink(String key) {
    final json = map[key];
    if (json == null) return null;
    final annotation = AnnotationJson.decode(json);
    return annotation is InkAnnotation
        ? annotation
        : throw FormatException('An erasure holds ink', json);
  }

  return StrokeErasure(before: ink('before'), after: ink('after'));
}

/// One pass of the partial eraser, over one or more Ink annotations.
///
/// Its [inverse] is an [EraseStrokeSegments] whose erasures run from
/// after to before, so it puts back the removed points and the annotations
/// the eraser removed whole.
final class EraseStrokeSegments extends _ChangeCommand {
  EraseStrokeSegments(List<StrokeErasure> erasures)
    : erasures = List.unmodifiable(erasures) {
    _requireNotEmpty(erasures, 'erasures');
  }

  static const _type = 'erase';

  final List<StrokeErasure> erasures;

  @override
  List<_Change> get _changes => [
    for (final e in erasures) _Change(e.before, e.after),
  ];

  @override
  EraseStrokeSegments inverse() =>
      EraseStrokeSegments([for (final e in erasures) e._inverse]);

  @override
  Map<String, Object?> toJson() => {
    'type': _type,
    'erasures': [
      for (final e in erasures)
        {
          'before': e.before == null ? null : AnnotationJson.encode(e.before!),
          'after': e.after == null ? null : AnnotationJson.encode(e.after!),
        },
    ],
  };
}

/// Several commands that undo and redo as one step, such as the moves of
/// one lasso drag. They apply in order.
final class CommandGroup extends AnnotationCommand {
  CommandGroup(List<AnnotationCommand> commands)
    : commands = List.unmodifiable(commands) {
    _requireNotEmpty(commands, 'commands');
  }

  static const _type = 'group';

  final List<AnnotationCommand> commands;

  @override
  CommandGroup inverse() =>
      CommandGroup([for (final c in commands.reversed) c.inverse()]);

  @override
  Set<int> get pageIndexes => {for (final c in commands) ...c.pageIndexes};

  @override
  Map<String, Object?> toJson() => {
    'type': _type,
    'commands': [for (final c in commands) c.toJson()],
  };
}

/// Replaces the whole document outline (FR-BOOK-003).
final class SetOutline extends AnnotationCommand {
  SetOutline({
    required List<OutlineItem> before,
    required List<OutlineItem> after,
  }) : before = List.unmodifiable(before),
       after = List.unmodifiable(after);

  static const _type = 'setOutline';
  final List<OutlineItem> before;
  final List<OutlineItem> after;

  @override
  Set<int> get pageIndexes => const {};

  @override
  SetOutline inverse() => SetOutline(before: after, after: before);

  @override
  Map<String, Object?> toJson() => {
    'type': _type,
    'before': [for (final item in before) item.toJson()],
    'after': [for (final item in after) item.toJson()],
  };
}

List<OutlineItem> _decodeOutline(Map<String, Object?> map, String key) => [
  for (final item in jsonField<List<Object?>>(map, key))
    OutlineItem.fromJson(item),
];
