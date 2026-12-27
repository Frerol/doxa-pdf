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
    required this.pageCount,
    required this.annotations,
    required this.reloadPage,
    required this.onError,
    this.saf,
    this.cacheDirectory,
    this.autosave = true,
    this.startTimer = Timer.new,
    this.strokeInProgress,
    this.finishInput,
    this.backups,
    this.backupOriginals,
    this.fileState,
    this.onExternalChange,
    this.onSaveRefused,
  }) : _identity = baseIdentity;

  static const quietPeriod = Duration(seconds: 5);

  final LibraryRepository library;
  final int documentId;
  final String location;
  final String displayName;
  final String path;
  final PdfEngine engine;
  final DocumentHandle document;
  final int pageCount;
  final DocumentAnnotations annotations;
  final void Function(int) reloadPage;
  final void Function(Object) onError;
  final PdfSaves? saf;
  final Future<String> Function()? cacheDirectory;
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

  /// Counts finished edits, to notice one made while a copy is written.
  int _edits = 0;

  DocumentFileState? _knownState;
  bool _overwrite = false;

  final _history = AnnotationHistory();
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
  bool get hasUnsavedChanges => _dirty || _history.hasUnsavedChanges;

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
      _group != null || (strokeInProgress?.call() ?? false);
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
    annotations.apply(command);
    _history.record(command);
    _historyChanges.notify();
    if (_group case final group?) {
      group.add(command);
    } else {
      await _finish(command);
    }
  }

  /// Also brackets a stroke so autosave waits for the pointer to lift.
  void beginGroup() {
    if (_saving != null || _disposed || _restoring || _recoveryBlocked) {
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
    if (_saving case final saving?) await saving;
    if (_history.undo() case final command?) {
      _historyChanges.notify();
      annotations.apply(command);
      await _finish(command);
    }
  }

  @override
  Future<void> redo() async {
    if (_saving case final saving?) await saving;
    if (_history.redo() case final command?) {
      _historyChanges.notify();
      annotations.apply(command);
      await _finish(command);
    }
  }

  Future<void> _finish(
    AnnotationCommand command, {
    List<AnnotationCommand>? replacement,
  }) {
    _dirty = true;
    _edits++;
    _saveChanges.notify();
    _editedPages.addAll(command.pageIndexes);
    _unjournaled.add((
      command: command,
      journalCommand: replacement == null ? _journalCommand(command) : command,
      replacement: replacement,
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
    if (_history.hasUnsavedChanges ||
        _overwrite ||
        _syncError != null ||
        _unjournaled.isNotEmpty ||
        _group != null) {
      return;
    }
    await library.discardJournal(documentId);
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
        await library.replaceJournal(_row, [...copied, edit.journalCommand]);
        _copiedInJournal = true;
      } else {
        await library.appendJournal(_row, edit.journalCommand);
      }
      _unjournaled.removeAt(0);
      if (_syncError == null) {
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
    final pages = {for (final command in commands) ...command.pageIndexes};
    await Future.wait([
      for (final page in pages)
        if (page >= 0 && page < pageCount) preparePage(page),
    ]);
    if (_disposed) return 0;
    final candidate = AnnotationStore([
      for (final page in pages) ...annotations.page(page).values,
    ]);
    for (final command in commands) {
      try {
        if (command.pageIndexes.any((p) => p < 0 || p >= pageCount)) {
          throw StateError('Journal page is missing');
        }
        candidate.apply(command);
        applied.add(command);
      } on StateError {
        if (!changed) rethrow;
      }
    }
    if (applied.isEmpty) {
      // Keep the original recovery log until the user discards it.
      _recoveryBlocked = true;
    } else {
      final group = CommandGroup(applied);
      annotations.apply(group);
      _history.record(group);
      _historyChanges.notify();
      if (changed || session.location != journalLocationOf(location)) {
        await _finish(group, replacement: applied);
      } else {
        _dirty = true;
        _saveChanges.notify();
        _editedPages.addAll(group.pageIndexes);
        _pending = _sync(group).catchError((Object error) {
          _syncError = error;
          onError(error);
        });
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
    if (_savedBefore.isEmpty && _savedIds.isEmpty) return command;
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
      ReorderAnnotations() => command,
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
      CommandGroup(:final commands) => CommandGroup(
        commands.map(_journalCommand).toList(),
      ),
    };
  }

  Future<void> _sync(AnnotationCommand command) async {
    switch (command) {
      case AddAnnotations(:final annotations):
        await engine.addAnnotations(document, annotations);
      case UpdateAnnotation(:final after):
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
      case CommandGroup(:final commands):
        for (final step in commands) {
          await _sync(step);
        }
    }
  }

  Future<bool> save() {
    if (_saving case final saving?) return saving;
    if (hasUnsavedChanges && (_disposed || _inputInProgress || _restoring)) {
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
      final result = await engine.save(document, destination);
      if (result case SaveFailed(:final reason)) throw StateError(reason.name);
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
    if (platform == null || cacheDirectory == null) return null;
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
      final journal = await library.journalFor(documentId);
      final commands = journal == null
          ? null
          : await library.journalCommands(journal);
      staging = await Directory(await cacheDirectory!())
          .createTemp('annotation-copy-');
      final copy = '${staging.path}/copy.pdf';
      final result = await engine.save(document, copy);
      if (result case SaveFailed(:final reason)) throw StateError(reason.name);
      final uri = await platform.saveCopy(copy, displayName);
      if (uri != null &&
          commands != null &&
          _dirty &&
          edits == _edits &&
          _group == null &&
          await _cannotSaveOriginal()) {
        await library.discardJournal(documentId);
        _copied = commands;
        _copiedInJournal = false;
        _history.markSaved();
        _dirty = false;
        _saveChanges.notify();
      }
      return uri;
    } finally {
      _copying = false;
      _schedule();
      await staging?.delete(recursive: true);
    }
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
    await library.discardJournal(documentId);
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
