// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_platform/doxa_platform.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';

import '../annotate/annotation_toolbar.dart';
import '../library/document_identity.dart';
import '../library/library_database.dart';
import '../library/library_repository.dart';
import '../library/original_backups.dart';
import 'annotation_layer.dart';
import 'outline_tree.dart';

/// Coordinates the overlay, durable log and editing instance (ADR-0013).
final class AnnotationSession implements ToolHistory {
  AnnotationSession({
    required this.library,
    required this.documentId,
    required this.location,
    required this.displayName,
    required String baseIdentity,
    required this.path,
    required this.engine,
    required this.document,
    required int pageCount,
    required this.annotations,
    required this.reloadPage,
    required this.onError,
    this.saf,
    this.cacheDirectory,
    this.prepareTextBoxes,
    this.autosave = true,
    this.startTimer = Timer.new,
    this.strokeInProgress,
    this.finishInput,
    this.backups,
    this.backupOriginals,
    this.fileState,
    this.onExternalChange,
    this.onSaveRefused,
    this.onOutlineRefused,
    this.onPagesChanged,
  }) : _identity = baseIdentity,
       _pageCount = pageCount; // ignore: prefer_initializing_formals

  static const quietPeriod = Duration(seconds: 5);

  final LibraryRepository library;
  final int documentId;
  final String location;
  final String displayName;
  final String path;
  final PdfEngine engine;
  final DocumentHandle document;
  int get pageCount => _pageCount;
  int _pageCount;
  final DocumentAnnotations annotations;
  final void Function(int) reloadPage;
  final void Function(Object) onError;
  final PdfSaves? saf;
  final Future<String> Function()? cacheDirectory;

  /// Gives the engine the fonts of text boxes before they are written
  /// (ADR-0023).
  final Future<void> Function(Iterable<TextBoxAnnotation> boxes)?
  prepareTextBoxes;
  final Timer Function(Duration, void Function()) startTimer;
  final bool Function()? strokeInProgress;

  /// Records what is drawn over several presses, a polyline (FR-NOTE-013),
  /// so that closing does not wait for it.
  final Future<void> Function()? finishInput;

  /// Where the document's original is kept before its first saved change,
  /// while [backupOriginals] says so (FR-SAVE-006).
  final OriginalBackups? backups;
  final bool Function()? backupOriginals;

  /// The document file's size and last change, null when it is gone
  /// (FR-FILE-008); no check without it.
  final Future<DocumentFileState?> Function()? fileState;

  /// Called when a save stops because the file changed or went away
  /// outside Doxa. The changes stay in the journal.
  final void Function(ExternalChange change)? onExternalChange;

  /// Called once per document when an autosave stops because the file must
  /// not or cannot be written (FR-FILE-010). Returns whether the user was
  /// told; if not, the next autosave tries again.
  final bool Function(SaveRefusal refusal)? onSaveRefused;

  /// Called when a save could not write the outline (ADR-0018); the
  /// annotations were saved.
  final void Function()? onOutlineRefused;

  /// Called when pages were inserted or removed, with the document as it is
  /// now and where each old page went (FR-NOTE-005).
  final void Function(DocumentInfo info, int? Function(int page) shift)?
  onPagesChanged;

  /// Whether pages are being inserted or removed: until that ends, page
  /// indexes here and in the engine differ, so nothing may be edited.
  ValueListenable<bool> get changingPages => _changingPages;
  final _changingPages = ValueNotifier<bool>(false);
  Future<void>? _pageChange;

  ValueListenable<List<OutlineItem>?> get outline => _outline;
  final _outline = ValueNotifier<List<OutlineItem>?>(null);
  Future<void>? _loadingOutline;
  Future<bool>? _outlineSupported;
  bool _outlineDisabled = false;

  /// Where the entries of the file lead, by id: an [OutlineItem] keeps
  /// only destinations inside the document.
  Map<String, LinkTarget> get outlineLinks => _outlineLinks;
  Map<String, LinkTarget> _outlineLinks = const {};

  // A copy changes the editing instance's paths while the journal still
  // refers to the original file.
  List<OutlineItem>? _diskOutline;
  List<OutlineItem>? _settledOutline;
  List<OutlineItem>? _engineOutline;
  List<OutlineItem>? _pendingOutline;
  Map<String, String> _engineOutlineIds = {};
  Map<String, String> _diskOutlineIds = {};
  final _journalOutlineIds = <String, String>{};

  Future<void> loadOutline() async {
    if (_outline.value != null) return;
    final loading = _loadingOutline ??= _loadOutline();
    try {
      await loading;
    } finally {
      if (_loadingOutline == loading) _loadingOutline = null;
    }
  }

  Future<void> _loadOutline() async {
    final nodes = await engine.outline(document);
    if (_disposed) return;
    final (items: tree, :links) = outlineItems(nodes);
    _outlineLinks = links;
    _engineOutlineIds = _diskOutlineIds = savedOutlineIds(tree);
    _engineOutline = _diskOutline = _settledOutline = tree;
    _outline.value = tree;
  }

  /// Whether [setOutline] works here: not in an encrypted document, nor
  /// after the outline was refused.
  Future<bool> canEditOutline() async {
    await loadOutline();
    await _writingCopy;
    if (_saving case final saving?) await saving;
    if (_disposed || _restoring || _recoveryBlocked) return false;
    return _canEditOutline();
  }

  Future<void> setOutline(List<OutlineItem> after) async {
    await loadOutline();
    if (_saving case final saving?) await saving;
    final before = _outline.value;
    if (before == null || _outlineDisabled) {
      throw StateError('Outline editing is unavailable');
    }
    await apply(SetOutline(before: before, after: after));
  }

  Future<bool> _probeOutlineEdits() async {
    // The engine checks encryption only for a non-null outline. Probe
    // before journalling, with saves held until the probe is cleared.
    try {
      await engine.setOutline(document, const []);
    } on PdfEngineException catch (error) {
      if (error.kind != EngineErrorKind.unsupportedEdit) rethrow;
      _outlineDisabled = true;
      return false;
    }
    await engine.setOutline(document, null);
    return true;
  }

  Future<bool> _canEditOutline() {
    if (_outlineDisabled) return Future.value(false);
    if (_outlineSupported case final supported?) return supported;
    final probe = _pending.then((_) => _probeOutlineEdits());
    _pending = probe.then<void>((_) {}).catchError(onError);
    return _outlineSupported = probe;
  }

  static Iterable<SetOutline> _outlineSteps(AnnotationCommand command) sync* {
    switch (command) {
      case SetOutline():
        yield command;
      case CommandGroup(:final commands):
        for (final step in commands) {
          yield* _outlineSteps(step);
        }
      default:
        break;
    }
  }

  List<OutlineItem>? _outlineAfter(AnnotationCommand command) {
    var tree = _outline.value;
    for (final step in commandSteps(command)) {
      if (step case SetOutline(:final before, :final after)) {
        if (_outlineDisabled) continue;
        if (!listEquals(tree, before)) {
          throw StateError('The outline differs from the command');
        }
        tree = after;
      } else {
        tree = _shiftedOutline(tree, step);
      }
    }
    return tree;
  }

  static List<OutlineItem>? _shiftedOutline(
    List<OutlineItem>? tree,
    AnnotationCommand command,
  ) => tree == null || !movesPages(command)
      ? tree
      : List.unmodifiable(
          shiftOutline(tree, (page) => shiftPage(command, page)),
        );

  void _applyCommand(AnnotationCommand command) {
    final tree = _outlineAfter(command);
    annotations.apply(command);
    _outline.value = tree;
  }

  /// Why the last save was refused, or null when it was not.
  SaveRefusal? get refusal => _refusal;
  SaveRefusal? _refusal;

  /// Whether the user knows about [refusal], so autosave stays quiet.
  bool refusalTold = false;

  /// Journal commands whose changes a verified copy holds while the file
  /// does not. The journal is empty then, and the next edit writes them
  /// back first: it may build on them, and replay starts from the file.
  List<AnnotationCommand>? _copied;
  bool _copiedInJournal = false;
  bool _copying = false;
  Future<void>? _writingCopy;

  /// Counts finished edits, to notice one made while a copy is written.
  int _edits = 0;

  DocumentFileState? _knownState;
  bool _overwrite = false;

  final _history = AnnotationHistory(trackOutline: false);
  String _identity;
  String get baseIdentity => _identity;
  bool autosave;
  Timer? _timer;
  Future<void> _pending = Future.value();
  Future<bool>? _saving;
  Object? _syncError;
  bool _recoveryBlocked = false;
  final _unjournaled =
      <
        ({
          AnnotationCommand command,
          AnnotationCommand journalCommand,
          List<AnnotationCommand>? replacement,
          bool synced,
        })
      >[];
  final _editedPages = <int>{};

  // PDFium can assign an /NM to a foreign annotation on its first update.
  // The editing instance uses it right away. The journal uses it once the
  // new name is on disk, because replay starts from the file.
  final _engineIds = <(int, String), String>{};
  final _savedIds = <(int, String), String>{};

  // The first command after a save must match PDFium's persisted values,
  // which can differ from the overlay in dates and coordinate precision.
  final _savedBefore = <(int, String), Annotation>{};
  List<AnnotationCommand>? _group;
  int _groupDepth = 0;
  bool _dirty = false;
  bool _disposed = false;

  bool _restoring = false;
  bool get _hasChanges =>
      _history.hasUnsavedChanges ||
      !listEquals(_outline.value, _settledOutline);

  bool get hasUnsavedChanges => _dirty || _hasChanges;

  /// Whether there are changes that only a save by hand writes to the
  /// file: autosave is off (#279).
  bool get needsSave => !autosave && hasUnsavedChanges;

  /// Notifies when [needsSave] may have changed, with [historyChanges].
  Listenable get saveChanges => _saveChanges;
  final _saveChanges = _Changes();
  bool readOnly = false;

  Future<bool> waitForSave() async {
    await finishInput?.call();
    await _saving;
    return !_inputInProgress && !_restoring;
  }

  bool get _inputInProgress =>
      _group != null ||
      _changingPages.value ||
      (strokeInProgress?.call() ?? false);
  bool get isBusy => _inputInProgress || _saving != null || _restoring;
  @override
  bool get canUndo => _history.canUndo;
  @override
  bool get canRedo => _history.canRedo;

  /// Notifies when [canUndo] or [canRedo] may have changed.
  @override
  Listenable get historyChanges => _historyChanges;
  final _historyChanges = _Changes();

  JournalSessionsCompanion get _row => JournalSessionsCompanion.insert(
    documentId: Value(documentId),
    baseIdentity: _identity,
    location: journalLocationOf(location),
    displayName: displayName,
    startedAt: DateTime.now(),
  );

  Future<void> preparePage(int page) => annotations.load(page);

  /// Applies immediately when the affected pages are already loaded.
  Future<void> apply(AnnotationCommand command) async {
    if (movesPages(command)) return _applyPages(command);
    if (_changingPages.value) throw StateError('Pages are changing');
    final pages = command.pageIndexes;
    if (pages.any((page) => page < 0 || page >= pageCount)) {
      throw RangeError('An annotation targets a missing page');
    }
    if (pages.any((page) => !annotations.isLoaded(page))) {
      await Future.wait(pages.map(preparePage));
    }
    if (_saving case final saving?) await saving;
    if (_disposed || _restoring || _recoveryBlocked) {
      throw StateError('Session is unavailable');
    }
    // A locked annotation only changes its flags (FR-ANNO-008).
    if (lockedEdits(command).isNotEmpty) {
      throw StateError('The annotation is locked');
    }
    if (_outlineSteps(command).isNotEmpty) {
      await loadOutline();
      await _writingCopy;
      if (_saving case final saving?) await saving;
      if (_disposed ||
          _restoring ||
          _recoveryBlocked ||
          !await _canEditOutline()) {
        throw StateError('Outline editing is unavailable');
      }
      if (_saving case final saving?) await saving;
      if (_disposed || _restoring || _recoveryBlocked || _outlineDisabled) {
        throw StateError('Outline editing is unavailable');
      }
      if (command case SetOutline(:final before, :final after)
          when listEquals(before, after)) {
        return;
      }
    }
    _applyCommand(command);
    _history.record(command);
    _historyChanges.notify();
    if (_group case final group?) {
      group.add(command);
    } else {
      await _finish(command);
    }
  }

  /// Inserts [pages] at [index] as one step to undo (FR-NOTE-005). Throws a
  /// [PdfEngineException] when this document cannot take them.
  Future<void> insertNotePages(int index, List<NotePage> pages) =>
      apply(InsertPages(index: index, pages: pages));

  Future<void> _applyPages(AnnotationCommand command) async {
    await _changePages(command);
    _history.record(command);
    _historyChanges.notify();
    await _finish(command, synced: true);
  }

  /// Unlike other commands, one that moves pages goes to the engine first:
  /// the reader cannot show a page the engine does not have.
  Future<void> _changePages(AnnotationCommand command) {
    final before = _pageChange;
    final change = () async {
      if (before != null) await before;
      await _changePagesNow(command);
    }();
    final done = change.catchError((Object _) {});
    _pageChange = done;
    unawaited(
      done.whenComplete(() {
        if (identical(_pageChange, done)) _pageChange = null;
      }),
    );
    return change;
  }

  Future<void> _changePagesNow(AnnotationCommand command) async {
    if (_group != null) throw StateError('A stroke is being drawn');
    _changingPages.value = true;
    try {
      // The outline shifts too, and is compared with the saved one.
      await loadOutline();
      await _writingCopy;
      if (_saving case final saving?) await saving;
      await _pending;
      await _flushEdits();
      if (_syncError case final error?) throw error;
      if (_disposed || _restoring || _recoveryBlocked) {
        throw StateError('Session is unavailable');
      }
      if (command case RemovePages(:final index, :final pages)) {
        for (var page = index; page < index + pages.length; page++) {
          await preparePage(page);
          if (annotations.page(page).isNotEmpty) {
            throw StateError('Page $page has annotations');
          }
        }
      }
      await _movePages(command);
    } finally {
      _changingPages.value = false;
      _schedule();
    }
  }

  DocumentInfo? _newInfo;

  /// Changes the engine's pages with [command], then everything here that
  /// is kept by page, with nothing in between.
  Future<void> _movePages(AnnotationCommand command) async {
    annotations.hold();
    try {
      await _sync(command);
      if (_disposed) return;
      Map<(int, String), T> moved<T>(
        Map<(int, String), T> old,
        T Function(T value, int page) onPage,
      ) => {
        for (final MapEntry(key: (page, id), :value) in old.entries)
          if (shiftPage(command, page) case final to?)
            (to, annotationIdOnPage(id, page, to)): onPage(value, to),
      };
      final ids = moved(_savedIds, (id, _) => id);
      final before = moved(_savedBefore, onPage);
      _savedIds
        ..clear()
        ..addAll(ids);
      _savedBefore
        ..clear()
        ..addAll(before);
      _applyCommand(command);
      final info = _newInfo!;
      _pageCount = info.pageCount;
      onPagesChanged?.call(info, (page) => shiftPage(command, page));
    } finally {
      _newInfo = null;
      annotations.release();
    }
  }

  void _noteEditedPages(AnnotationCommand command) {
    for (final step in commandSteps(command)) {
      if (movesPages(step)) {
        final pages = {for (final page in _editedPages) ?shiftPage(step, page)};
        _editedPages
          ..clear()
          ..addAll(pages);
      } else {
        _editedPages.addAll(step.pageIndexes);
      }
    }
  }

  /// Also brackets a stroke so autosave waits for the pointer to lift.
  void beginGroup() {
    if (_saving != null ||
        (_outline.value != null && _writingCopy != null) ||
        _disposed ||
        _restoring ||
        _changingPages.value ||
        _recoveryBlocked) {
      throw StateError('Session is unavailable');
    }
    _timer?.cancel();
    _group ??= [];
    _groupDepth++;
    _history.beginGroup();
  }

  Future<void> endGroup() async {
    _history.endGroup();
    _historyChanges.notify();
    if (--_groupDepth > 0) return;
    final commands = _group!;
    _group = null;
    if (commands.isEmpty) {
      _schedule();
    } else {
      await _finish(
        commands.length == 1 ? commands.single : CommandGroup(commands),
      );
    }
  }

  @override
  Future<void> undo() async {
    if (_pageChange case final change?) await change;
    if (_saving case final saving?) await saving;
    await _stepHistory(_history.undo, back: _history.redo);
  }

  @override
  Future<void> redo() async {
    if (_pageChange case final change?) await change;
    if (_saving case final saving?) await saving;
    await _stepHistory(_history.redo, back: _history.undo);
  }

  static AnnotationCommand? _withoutOutline(AnnotationCommand command) {
    return switch (command) {
      SetOutline() => null,
      CommandGroup(:final commands) => switch ([
        for (final step in commands) ?_withoutOutline(step),
      ]) {
        [] => null,
        final kept => CommandGroup(kept),
      },
      _ => command,
    };
  }

  Future<void> _stepHistory(
    AnnotationCommand? Function() step, {
    required AnnotationCommand? Function() back,
  }) async {
    if (_outline.value != null) {
      await _writingCopy;
      if (_disposed || _restoring || _recoveryBlocked) return;
    }
    final command = step();
    if (command == null) return;
    if (movesPages(command)) {
      try {
        await _changePages(command);
      } on Object catch (error) {
        // Nothing changed, so the step is still there to take.
        back();
        onError(error);
        return;
      }
      _historyChanges.notify();
      return _finish(command, synced: true);
    }
    final applicable = _outlineDisabled ? _withoutOutline(command) : command;
    _historyChanges.notify();
    if (applicable != null) {
      _applyCommand(applicable);
      await _finish(applicable);
    }
  }

  Future<void> _finish(
    AnnotationCommand command, {
    List<AnnotationCommand>? replacement,
    bool synced = false,
  }) {
    _dirty = true;
    _edits++;
    _saveChanges.notify();
    _noteEditedPages(command);
    _unjournaled.add((
      command: command,
      journalCommand: replacement == null ? _journalCommand(command) : command,
      replacement: replacement,
      synced: synced,
    ));
    _pending = _pending
        .then((_) => _flushEdits())
        .then((_) => _settleIfSaved())
        .catchError(onError);
    _schedule();
    return _pending;
  }

  /// Undo or redo back to the last save leaves nothing to save or recover
  /// (#279): the file already holds these annotations.
  Future<void> _settleIfSaved() async {
    if (_hasChanges ||
        _overwrite ||
        _syncError != null ||
        _unjournaled.isNotEmpty ||
        _group != null) {
      return;
    }
    if (_copiedInJournal) {
      // Back at the copy: the library describes the original again.
      await _discardChanges();
    } else {
      await library.discardJournal(documentId);
    }
    _copiedInJournal = false;
    _timer?.cancel();
    _dirty = false;
    _saveChanges.notify();
  }

  Future<void> _flushEdits() async {
    while (_unjournaled.isNotEmpty) {
      final edit = _unjournaled.first;
      if (edit.replacement case final replacement?) {
        await library.replaceJournal(_row, replacement);
      } else if (_copied case final copied? when !_copiedInJournal) {
        await library.replaceJournal(_row, [
          ...copied,
          edit.journalCommand,
        ], movePages: true);
        _filePage = null;
        _copiedInJournal = true;
      } else {
        await library.appendJournal(_row, edit.journalCommand);
      }
      _unjournaled.removeAt(0);
      if (_syncError == null && !edit.synced) {
        try {
          await _sync(edit.command);
        } on Object catch (error) {
          // A decomposed command may have reached the engine only in part.
          // Keep logging edits, but require replay on a fresh instance to save.
          _syncError = error;
          onError(error);
        }
      }
    }
  }

  int? Function(int page)? _filePage;

  Future<void> _discardChanges() async {
    // A tab closing after a copy has nothing more to give up.
    if (await library.discardChanges(documentId) case final shift?) {
      _filePage = shift;
    }
  }

  /// The page the library knows [page] by. They differ when inserted pages
  /// were given up, or went only to a copy.
  int libraryPage(int page) {
    final shift = _filePage;
    return shift == null ? page : nearestPage(page, shift);
  }

  void _schedule() {
    _timer?.cancel();
    if (!_disposed && autosave && !_inputInProgress && _dirty) {
      _timer = startTimer(quietPeriod, backgroundSave);
    }
  }

  void onStrokeChanged() => _schedule();

  void updateAutosave(bool enabled) {
    if (autosave == enabled) return;
    autosave = enabled;
    _saveChanges.notify();
    _schedule();
  }

  void backgroundSave() {
    // The system picker of a copy sends the app to the background.
    if (autosave && !_copying) unawaited(_autosave());
  }

  Future<void> _autosave() async {
    if (await save() || refusalTold) return;
    if (_refusal case final refusal?) {
      refusalTold = onSaveRefused?.call(refusal) ?? false;
    }
  }

  /// The caller confirms recovery before invoking this method.
  /// Returns the number of entries that did not fit a changed file.
  Future<int> restore(JournalSessionRow session) async {
    _restoring = true;
    try {
      return await _restore(session);
    } finally {
      _restoring = false;
    }
  }

  Future<int> _restore(JournalSessionRow session) async {
    final changed = session.baseIdentity != _identity;
    final commands = await library.journalCommands(session);
    final applied = <AnnotationCommand>[];
    final journal = <AnnotationCommand>[];
    final hasOutline = commands.any((c) => _outlineSteps(c).isNotEmpty);
    if (hasOutline || commands.any(movesPages)) await loadOutline();
    if (hasOutline) await _canEditOutline();
    var tree = _outline.value;
    // PDFium does not report whether a source entry is expanded.
    bool matches(List<OutlineItem> current, List<OutlineItem> expected) =>
        current.length == expected.length &&
        current.indexed.every((entry) {
          final (index, item) = entry;
          final other = expected[index];
          return item.id == other.id &&
              item.title == other.title &&
              item.target == other.target &&
              (item.open == null || item.open == other.open) &&
              matches(item.children, other.children);
        });

    AnnotationCommand rebase(AnnotationCommand command) {
      switch (command) {
        case SetOutline(:final before, :final after):
          if (tree == null ||
              _outlineDisabled ||
              (changed && !matches(tree!, before))) {
            throw StateError('Journal outline differs from the file');
          }
          final step = SetOutline(before: tree!, after: after);
          tree = after;
          return step;
        case CommandGroup(:final commands):
          return CommandGroup(commands.map(rebase).toList());
        default:
          tree = _shiftedOutline(tree, command);
          return command;
      }
    }

    // The page of the file that [page] was before [moves], or null for a
    // page they inserted.
    int? inFile(int page, List<AnnotationCommand> moves) {
      int? at = page;
      for (final move in moves.reversed) {
        at = at == null ? null : shiftPage(move.inverse(), at);
      }
      return at;
    }

    final moves = <AnnotationCommand>[];
    final pages = <int>{};
    for (final step in commands.expand(commandSteps)) {
      if (movesPages(step)) {
        moves.add(step);
      } else {
        pages.addAll([
          for (final page in step.pageIndexes) ?inFile(page, moves),
        ]);
      }
    }
    await Future.wait([
      for (final page in pages)
        if (page >= 0 && page < pageCount) preparePage(page),
    ]);
    if (_disposed) return 0;
    final candidate = AnnotationStore([
      for (final page in pages) ...annotations.page(page).values,
    ]);
    moves.clear();
    var count = pageCount;
    for (final command in commands) {
      final previous = tree;
      try {
        // A redone recovery is a group whose steps count pages in turn.
        var pagesNow = count;
        final moved = [...moves];
        for (final step in commandSteps(command)) {
          if (step.pageIndexes.any((p) => p < 0 || p >= pagesNow)) {
            throw StateError('Journal page is missing');
          }
          switch (step) {
            case InsertPages(:final index, :final pages):
              if (index > pagesNow) {
                throw StateError('Journal page is missing');
              }
              pagesNow += pages.length;
              moved.add(step);
            case RemovePages(:final index, :final pages):
              // In a file that changed, these could be pages of its own.
              if (index + pages.length > pagesNow ||
                  (changed &&
                      Iterable<int>.generate(pages.length)
                          .any((i) => inFile(index + i, moved) != null))) {
                throw StateError('Journal page is not a note page');
              }
              pagesNow -= pages.length;
              moved.add(step);
            default:
          }
        }
        final rebased = rebase(command);
        candidate.apply(rebased);
        applied.add(rebased);
        journal.add(command);
        moves
          ..clear()
          ..addAll(moved);
        count = pagesNow;
      } on StateError {
        tree = previous;
        if (!changed &&
            !(_outlineDisabled && _outlineSteps(command).isNotEmpty)) {
          rethrow;
        }
        // Later commands count pages with this change.
        if (movesPages(command)) break;
      }
    }
    if (applied.isEmpty) {
      // Keep the original recovery log until the user discards it.
      _recoveryBlocked = true;
    } else {
      final group = CommandGroup(applied);
      final synced = movesPages(group);
      if (synced) {
        try {
          await _movePages(group);
        } on Object {
          // The journal stays for another try.
          _recoveryBlocked = true;
          rethrow;
        }
      } else {
        _applyCommand(group);
      }
      _history.record(group);
      _historyChanges.notify();
      if (journal.length != commands.length ||
          changed ||
          session.location != journalLocationOf(location)) {
        await _finish(group, replacement: applied, synced: synced);
      } else {
        _dirty = true;
        _saveChanges.notify();
        _noteEditedPages(group);
        if (!synced) {
          _pending = _sync(group).catchError((Object error) {
            _syncError = error;
            onError(error);
          });
        }
        _schedule();
        await _pending;
      }
    }
    return commands.length - applied.length;
  }

  Annotation _withId(Annotation annotation, Map<(int, String), String> ids) {
    final id = ids[(annotation.pageIndex, annotation.id)];
    if (id == null) return annotation;
    return AnnotationJson.decode({
      ...AnnotationJson.encode(annotation),
      'id': id,
    });
  }

  AnnotationCommand _journalCommand(AnnotationCommand command) {
    if (_savedBefore.isEmpty &&
        _savedIds.isEmpty &&
        _outlineSteps(command).isEmpty) {
      return command;
    }
    List<OutlineItem> outlineIds(List<OutlineItem> tree) => rewriteOutlineIds(
      tree,
      _diskOutlineIds,
      freshId: (id) => AnnotationId.isValid(id)
          ? id
          : _journalOutlineIds.putIfAbsent(id, OutlineItem.newId),
    );
    Annotation before(Annotation a) =>
        _savedBefore.remove((a.pageIndex, a.id)) ?? _withId(a, _savedIds);
    Annotation after(Annotation a) => _withId(a, _savedIds);
    return switch (command) {
      AddAnnotations(:final annotations) => AddAnnotations(
        annotations.map(after).toList(),
      ),
      DeleteAnnotations(:final annotations) => DeleteAnnotations(
        annotations.map(before).toList(),
      ),
      UpdateAnnotation(before: final a, after: final b) => UpdateAnnotation(
        before: before(a),
        after: after(b),
      ),
      // Reordering only uses Doxa ids, which already have a persistent /NM.
      ReorderAnnotations() || InsertPages() || RemovePages() => command,
      OriginalPageCommand() => throw UnsupportedError('Original page editing'),
      MoveAnnotations(before: final from, after: final to) => CommandGroup([
        for (final (i, a) in from.indexed)
          UpdateAnnotation(before: before(a), after: after(to[i])),
      ]),
      EraseStrokeSegments(:final erasures) => EraseStrokeSegments([
        for (final e in erasures)
          StrokeErasure(
            before: e.before == null
                ? null
                : before(e.before!) as InkAnnotation,
            after: e.after == null ? null : after(e.after!) as InkAnnotation,
          ),
      ]),
      SetOutline(:final before, :final after) => SetOutline(
        before: outlineIds(before),
        after: outlineIds(after),
      ),
      CommandGroup(:final commands) => CommandGroup(
        commands.map(_journalCommand).toList(),
      ),
    };
  }

  Future<void> _sync(AnnotationCommand command) async {
    switch (command) {
      case OriginalPageCommand():
        throw UnsupportedError('Original page editing');
      case InsertPages(:final index, :final pages):
        _newInfo = await engine.insertPages(document, index, pages);
        _shiftEngineState(command);
      case RemovePages(:final index, :final pages):
        _newInfo = await engine.deletePages(document, index, pages.length);
        _shiftEngineState(command);
      case AddAnnotations(:final annotations):
        await prepareTextBoxes?.call(annotations.whereType());
        await engine.addAnnotations(document, annotations);
      case UpdateAnnotation(:final after):
        if (after is TextBoxAnnotation) await prepareTextBoxes?.call([after]);
        final written = await engine.updateAnnotation(
          document,
          _withId(after, _engineIds),
        );
        if (after.id != written.id) {
          _engineIds[(after.pageIndex, after.id)] = written.id;
        }
        if (!after.byDoxa && !_disposed) reloadPage(after.pageIndex);
      case DeleteAnnotations(:final annotations):
        for (final page in command.pageIndexes) {
          final deleted = annotations.where((a) => a.pageIndex == page);
          await engine.deleteAnnotations(document, page, [
            for (final a in deleted) _engineIds[(page, a.id)] ?? a.id,
          ]);
          if (deleted.any((a) => !a.byDoxa) && !_disposed) reloadPage(page);
        }
      case ReorderAnnotations(:final pageIndex, :final after):
        await engine.reorderAnnotations(document, pageIndex, [
          for (final id in after) _engineIds[(pageIndex, id)] ?? id,
        ]);
      case MoveAnnotations(:final before, :final after):
        for (final (i, annotation) in after.indexed) {
          await _sync(UpdateAnnotation(before: before[i], after: annotation));
        }
      case EraseStrokeSegments(:final erasures):
        for (final erasure in erasures) {
          await _sync(switch ((erasure.before, erasure.after)) {
            (null, final after!) => AddAnnotations([after]),
            (final before!, null) => DeleteAnnotations([before]),
            (final before!, final after!) => UpdateAnnotation(
              before: before,
              after: after,
            ),
          });
        }
      case SetOutline(:final after):
        if (_outlineDisabled) return;
        final tree = listEquals(after, _engineOutline) ? null : after;
        final sources = <String, OutlineItem>{};
        void index(List<OutlineItem> items) {
          for (final item in items) {
            sources[item.id] = item;
            index(item.children);
          }
        }
        index(_engineOutline!);
        List<OutlineEntry> entries(List<OutlineItem> items) => [
          for (final item in items)
            OutlineEntry(
              source: _engineOutlineIds[item.id]
                  ?.split('.')
                  .map(int.parse)
                  .toList(),
              title: item.title == sources[item.id]?.title ? null : item.title,
              destination: switch (item.target) {
                final target? when target != sources[item.id]?.target =>
                  PdfDestination(target.page, x: target.x, y: target.y),
                _ => null,
              },
              open: item.open,
              children: entries(item.children),
            ),
        ];
        await engine.setOutline(document, tree == null ? null : entries(tree));
        _pendingOutline = tree;
      case CommandGroup(:final commands):
        for (final step in commands) {
          await _sync(step);
        }
    }
  }

  /// What is known of the engine's document moves with its pages.
  void _shiftEngineState(AnnotationCommand command) {
    final ids = {
      for (final MapEntry(key: (page, id), :value) in _engineIds.entries)
        if (shiftPage(command, page) case final to?)
          (to, annotationIdOnPage(id, page, to)): value,
    };
    _engineIds
      ..clear()
      ..addAll(ids);
    _engineOutline = _shiftedOutline(_engineOutline, command);
    _pendingOutline = _shiftedOutline(_pendingOutline, command);
    _outlineLinks = {
      for (final MapEntry(:key, :value) in _outlineLinks.entries)
        if (value case GoToTarget(:final destination))
          if (shiftPage(command, destination.pageIndex) case final page?)
            key: GoToTarget(
              PdfDestination(
                page,
                x: destination.x,
                y: destination.y,
                zoom: destination.zoom,
              ),
            )
          else
            ...const <String, LinkTarget>{}
        else
          key: value,
    };
  }

  Future<bool> save() {
    if (_saving case final saving?) return saving;
    if (hasUnsavedChanges &&
        (_disposed ||
            _inputInProgress ||
            _restoring ||
            (_copying && _outline.value != null))) {
      return Future.value(false);
    }
    if (!_dirty) return Future.value(true);
    _timer?.cancel();
    return _saving = _save().whenComplete(() => _saving = null);
  }

  /// Notes the file's state as Doxa opened it, to notice later changes.
  Future<void> watchFile() async {
    _knownState = await _probe();
  }

  /// Whether the file changed or went away outside Doxa since it was opened
  /// or last saved; null when it did not, or when that cannot be told.
  Future<ExternalChange?> checkFile() async {
    if (fileState == null) return null;
    final known = _knownState;
    final now = await _probe();
    if (now == null) return _probeFailed ? null : ExternalChange.removed;
    if (known != null && now != known) return ExternalChange.changed;
    return null;
  }

  /// Saves over a file that changed outside Doxa, once the user agreed.
  Future<bool> overwrite() {
    _overwrite = true;
    _dirty = true;
    return save();
  }

  bool _probeFailed = false;

  Future<DocumentFileState?> _probe() async {
    _probeFailed = false;
    try {
      return await fileState?.call();
    } on Object catch (error) {
      // A state that cannot be read is not a change.
      debugPrint('Doxa: cannot check the file: $error');
      _probeFailed = true;
      return null;
    }
  }

  Future<bool> _save() async {
    Directory? staging;
    _refusal = null;
    try {
      await _pending;
      await _flushEdits();
      if (_syncError case final error?) throw error;
      // Never write over a file another app changed or removed without
      // asking (FR-FILE-008).
      if (!_overwrite) {
        if (await checkFile() case final change?) {
          if (change == ExternalChange.removed) readOnly = true;
          onExternalChange?.call(change);
          return false;
        }
      }
      final platform = saf;
      _refusal = await _findRefusal();
      readOnly = _refusal == SaveRefusal.readOnly;
      if (_refusal != null) return false;
      if (platform != null) {
        staging = await Directory(await cacheDirectory!())
            .createTemp('annotation-');
      }
      if (backups case final backups? when backupOriginals?.call() ?? false) {
        // The file at [path] is still the document as it was opened: the
        // engine has not written it yet.
        try {
          await backups.keep(documentId, path);
        } on FileSystemException catch (error) {
          // The changes matter more than the copy: save them anyway.
          debugPrint('Doxa: cannot keep the original: $error');
        }
      }
      final destination = staging == null ? path : '${staging.path}/saved.pdf';
      await _saveEngine(destination);
      final identity = await documentIdentity(destination);
      await platform?.writeBack(location, destination);
      final persisted = <(int, String), Annotation>{};
      for (final page in _editedPages) {
        final written = {
          for (final a in await engine.annotations(document, page)) a.id: a,
        };
        for (final a in annotations.page(page).values) {
          final key = (page, a.id);
          final saved = written[_engineIds[key] ?? a.id];
          if (saved != null && saved != a) persisted[key] = saved;
        }
      }
      await library.completeAnnotationSave(documentId, identity);
      _copied = null;
      _copiedInJournal = false;
      _editedPages.clear();
      _savedBefore.addAll(persisted);
      _savedIds.addAll(_engineIds);
      _diskOutline = _settledOutline = _engineOutline;
      _diskOutlineIds = _engineOutlineIds;
      _journalOutlineIds.clear();
      _identity = identity;
      _history.markSaved();
      _dirty = false;
      _overwrite = false;
      _saveChanges.notify();
      // Doxa's own write changed the file: that is the state to compare.
      if (fileState != null) _knownState = await _probe();
      return true;
    } on Object catch (error) {
      onError(error);
      return false;
    } finally {
      if (staging != null) {
        try {
          await staging.delete(recursive: true);
        } on FileSystemException {
          // Cache cleanup does not change the result of a verified save.
        }
      }
    }
  }

  Future<void> _saveEngine(String destination) async {
    switch (await engine.save(document, destination)) {
      case SaveFailed(:final reason):
        throw StateError(reason.name);
      case Saved(outline: OutlineSave.written):
        if (_pendingOutline case final tree?) {
          _engineOutline = tree;
          _engineOutlineIds = savedOutlineIds(tree);
          // An entry the file lost comes back without its link.
          _outlineLinks = {
            for (final MapEntry(:key, :value) in _outlineLinks.entries)
              if (_engineOutlineIds.containsKey(key)) key: value,
          };
        }
        _pendingOutline = null;
      case Saved(outline: OutlineSave.refused):
        _pendingOutline = null;
        if (_outlineDisabled) return;
        _outlineDisabled = true;
        _outline.value = _engineOutline;
        onOutlineRefused?.call();
        await _dropRefusedOutline();
        await _settleIfSaved();
      case Saved():
        break;
    }
  }

  Future<void> _dropRefusedOutline() async {
    final journal = await library.journalFor(documentId);
    if (journal == null) return;
    final commands = await library.journalCommands(journal);
    await library.replaceJournal(_row, [
      for (final command in commands) ?_withoutOutline(command),
      // A previous copy may already contain outline edits that the
      // original still needs for recovery. Not after a page change, which
      // the outline on disk does not have.
      if (!commands.any(movesPages) &&
          !listEquals(_diskOutline, _engineOutline))
        _journalCommand(
          SetOutline(before: _diskOutline!, after: _engineOutline!),
        ),
    ]);
  }

  /// Why Doxa must not or cannot write the document's file, if so
  /// (FR-FILE-010).
  Future<SaveRefusal?> _findRefusal() async {
    if (saf case final platform? when !await platform.canWrite(location)) {
      return SaveRefusal.readOnly;
    }
    // A full save breaks digital signatures (ADR-0008, R15).
    if (await engine.signatureCount(document) != 0) return SaveRefusal.signed;
    return null;
  }

  /// Saves the document with its changes as a new file through the system
  /// picker, leaving the original file alone; the URI of the copy, or null
  /// when cancelled or not possible here.
  ///
  /// When the original cannot be saved, the verified copy settles the
  /// changes: nothing is left to save or recover (FR-FILE-010).
  Future<String?> saveCopy() async {
    final platform = saf;
    if (platform == null ||
        cacheDirectory == null ||
        (_outline.value != null &&
            (_copying || _inputInProgress || _restoring))) {
      return null;
    }
    Directory? staging;
    _copying = true;
    _timer?.cancel();
    try {
      await _saving;
      await _pending;
      await _flushEdits();
      // The editing instance may hold only part of the changes.
      if (_syncError case final error?) throw error;
      final edits = _edits;
      staging = await Directory(await cacheDirectory!())
          .createTemp('annotation-copy-');
      final copy = '${staging.path}/copy.pdf';
      // The paths change as soon as the engine saves, before the picker.
      // Queue the write alongside edits so that none can use stale paths.
      if (_outline.value != null && _inputInProgress) return null;
      final writing = _pending.then((_) async {
        if (_syncError case final error?) throw error;
        await _saveEngine(copy);
        final journal = await library.journalFor(documentId);
        return journal == null ? null : library.journalCommands(journal);
      });
      _pending = _writingCopy = writing
          .then<void>((_) {})
          .catchError((Object _) {});
      final commands = await writing;
      _writingCopy = null;
      final uri = await platform.saveCopy(copy, displayName);
      if (uri != null &&
          commands != null &&
          await _cannotSaveOriginal() &&
          // Asked last: nothing may change between this and the marks below.
          _dirty &&
          edits == _edits &&
          !_changingPages.value &&
          _group == null) {
        _copied = commands;
        _copiedInJournal = false;
        _history.markSaved();
        _settledOutline = _engineOutline;
        _dirty = false;
        _saveChanges.notify();
        // The library describes the original again, which has no change.
        // Edits made from here on are logged after this.
        final discarding = _pending.then((_) => _discardChanges());
        _pending = discarding.catchError((Object _) {});
        await discarding;
      }
      return uri;
    } finally {
      _writingCopy = null;
      _copying = false;
      _schedule();
      await staging?.delete(recursive: true);
    }
  }

  /// Writes a copy for printing to [path], with the unsaved changes and
  /// without saving them (FR-SAVE-007).
  Future<void> writePrintCopy(String path, {required bool annotations}) async {
    await finishInput?.call();
    await _saving;
    await _pending;
    await _flushEdits();
    // The editing instance may hold only part of the changes.
    if (_syncError case final error?) throw error;
    final result = await engine.writePrintCopy(
      document,
      path,
      annotations: annotations,
    );
    if (result case SaveFailed(:final reason)) throw StateError(reason.name);
  }

  Future<bool> _cannotSaveOriginal() async {
    try {
      return await _findRefusal() != null;
    } on Object catch (error) {
      // Keep the changes for recovery when that cannot be told.
      debugPrint('Doxa: cannot check whether the file can be saved: $error');
      return false;
    }
  }

  /// Clears the recovery log when the tab is about to close.
  Future<void> discard() async {
    _timer?.cancel();
    await _saving;
    await _pending;
    await _discardChanges();
    _dirty = false;
    _saveChanges.notify();
  }

  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    await _saving;
    await _pending;
    _historyChanges.dispose();
    _saveChanges.dispose();
    _outline.dispose();
    _changingPages.dispose();
  }
}

final class _Changes extends ChangeNotifier {
  void notify() => notifyListeners();
}

/// A document file's size and last change (FR-FILE-008).
typedef DocumentFileState = ({int size, int lastModified});

/// Why Doxa does not save over a document's file (FR-FILE-010).
enum SaveRefusal {
  /// The file, or Doxa's access to it, is read-only.
  readOnly,

  /// A save would invalidate the document's digital signatures (R15).
  signed,
}

/// What happened to the document's file outside Doxa.
enum ExternalChange { changed, removed }
