// SPDX-License-Identifier: GPL-3.0-or-later
import 'annotation_command.dart';

/// The undo and redo history of one document's annotations (FR-ANNO-001).
///
/// It holds commands only; the caller applies them to the
/// [AnnotationStore], the engine and the journal. [record] takes a command
/// that has just been applied; [undo] and [redo] return the command the
/// caller must apply next.
final class AnnotationHistory {
  /// Keeps at most [capacity] undo steps; the oldest goes first.
  AnnotationHistory({this.capacity = defaultCapacity, this.trackOutline = true})
    : assert(capacity > 0, 'The history keeps at least one step');

  /// FR-ANNO-001 asks for at least 100 steps.
  static const defaultCapacity = 100;

  final int capacity;

  /// A caller that compares outline snapshots separately can track only
  /// annotation changes here while still undoing both in the same step.
  final bool trackOutline;

  final _undo = <_HistoryStep>[];
  final _redo = <_HistoryStep>[];
  int _revision = 0;
  int _savedRevision = 0;
  int _nextRevision = 0;

  /// The commands of the open group, or null when none is open.
  List<AnnotationCommand>? _group;
  int _groupDepth = 0;

  /// Commands retained on either side of the current revision.
  Iterable<AnnotationCommand> get retainedCommands sync* {
    for (final step in _undo) {
      yield step.command;
    }
    for (final step in _redo) {
      yield step.command;
    }
  }

  bool get canUndo => _group == null && _undo.isNotEmpty;

  /// The next step that undo would take, without moving the history.
  AnnotationCommand? get nextUndo => canUndo ? _undo.last.command : null;

  bool get canRedo => _group == null && _redo.isNotEmpty;

  /// Whether the tracked changes differ from the last saved revision.
  bool get hasUnsavedChanges =>
      _savedRevision != _revision || (_group?.any(_tracks) ?? false);

  bool _tracks(AnnotationCommand command) =>
      trackOutline || command.pageIndexes.isNotEmpty || movesPages(command);

  /// Records [command], already applied, as a new step, or as part of the
  /// open group. It clears redo.
  void record(AnnotationCommand command) {
    final group = _group;
    if (group != null) {
      group.add(command);
      return;
    }
    _push(command);
  }

  /// Starts a group: the commands recorded until the matching [endGroup]
  /// become one step, as a lasso drag does. Groups may nest; only the
  /// outermost one makes a step.
  void beginGroup() {
    _groupDepth++;
    _group ??= [];
  }

  /// Ends the group [beginGroup] started. A group without commands adds
  /// no step.
  void endGroup() {
    if (_groupDepth == 0) throw StateError('No group is open');
    if (--_groupDepth > 0) return;
    final commands = _group!;
    _group = null;
    if (commands.isEmpty) return;
    _push(commands.length == 1 ? commands.single : CommandGroup(commands));
  }

  /// Steps back: returns the command that undoes the last step, for the
  /// caller to apply, or null when there is nothing to undo.
  AnnotationCommand? undo() {
    _requireNoGroup();
    if (_undo.isEmpty) return null;
    final step = _undo.removeLast();
    _redo.add(step);
    _revision = step.before;
    return step.command.inverse();
  }

  /// Steps forward again: returns the command to apply, or null when there
  /// is nothing to redo.
  AnnotationCommand? redo() {
    _requireNoGroup();
    if (_redo.isEmpty) return null;
    final step = _redo.removeLast();
    _undo.add(step);
    _revision = step.after;
    return step.command;
  }

  /// Marks the current state as saved.
  void markSaved() {
    _requireNoGroup();
    _savedRevision = _revision;
  }

  void _push(AnnotationCommand command) {
    final after = _tracks(command) ? ++_nextRevision : _revision;
    _undo.add((command: command, before: _revision, after: after));
    _revision = after;
    _redo.clear();
    if (_undo.length > capacity) _undo.removeAt(0);
  }

  void _requireNoGroup() {
    if (_group != null) throw StateError('A group is open');
  }
}

typedef _HistoryStep = ({AnnotationCommand command, int before, int after});
