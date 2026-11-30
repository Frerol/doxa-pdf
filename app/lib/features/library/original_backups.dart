// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'library_repository.dart';

/// A kept original of a library document (FR-SAVE-006).
typedef OriginalBackup = ({
  int documentId,
  String path,
  int size,
  DateTime kept,
});

/// Copies of documents as they were before Doxa first saved changes to
/// them (FR-SAVE-006), one per library document, in the app's own storage.
///
/// A copy is taken once: later saves keep the first one. When the copies
/// grow past [limitBytes], the oldest go first, but never the one just
/// taken.
final class OriginalBackups {
  OriginalBackups(this._directory, {this.limitBytes = defaultLimitBytes});

  static const defaultLimitBytes = 500 * 1024 * 1024;

  final Future<String> Function() _directory;
  final int limitBytes;

  Future<Directory> get _folder async =>
      Directory(await _directory()).create(recursive: true);

  Future<File> _file(int documentId) async =>
      File('${(await _folder).path}/document-$documentId.pdf');

  /// The kept original of [documentId], or null.
  Future<OriginalBackup?> backupOf(int documentId) async {
    final file = await _file(documentId);
    if (!await file.exists()) return null;
    final stat = await file.stat();
    return (
      documentId: documentId,
      path: file.path,
      size: stat.size,
      kept: stat.modified,
    );
  }

  /// Keeps a copy of [source] as [documentId]'s original, unless one is
  /// kept already. The copy is written to a temporary file and renamed, so
  /// a failed copy never stands as an original.
  Future<void> keep(int documentId, String source) async {
    final file = await _file(documentId);
    if (await file.exists()) return;
    final temp = File('${file.path}.tmp');
    await File(source).copy(temp.path);
    await temp.rename(file.path);
    await _prune(keep: documentId);
  }

  /// Every kept original, newest first.
  Future<List<OriginalBackup>> list() async {
    final folder = await _folder;
    final pattern = RegExp(r'^document-(\d+)\.pdf$');
    final out = <OriginalBackup>[];
    await for (final entity in folder.list()) {
      if (entity is! File) continue;
      final match = pattern.firstMatch(entity.uri.pathSegments.last);
      if (match == null) continue;
      final stat = await entity.stat();
      out.add((
        documentId: int.parse(match[1]!),
        path: entity.path,
        size: stat.size,
        kept: stat.modified,
      ));
    }
    out.sort((a, b) => b.kept.compareTo(a.kept));
    return out;
  }

  Future<void> delete(int documentId) async {
    final file = await _file(documentId);
    if (await file.exists()) await file.delete();
  }

  Future<void> _prune({required int keep}) async {
    final all = await list();
    var total = all.fold(0, (sum, b) => sum + b.size);
    for (final backup in all.reversed) {
      if (total <= limitBytes) break;
      if (backup.documentId == keep) continue;
      await File(backup.path).delete();
      total -= backup.size;
    }
  }
}

/// Gives the reader and the settings the app's [OriginalBackups].
class OriginalBackupsScope extends InheritedWidget {
  const OriginalBackupsScope({
    super.key,
    required this.backups,
    this.library,
    required super.child,
  });

  final OriginalBackups backups;

  /// The documents the originals belong to.
  final LibraryRepository? library;

  static OriginalBackups? maybeOf(BuildContext context) =>
      scopeOf(context)?.backups;

  static OriginalBackupsScope? scopeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<OriginalBackupsScope>();

  @override
  bool updateShouldNotify(OriginalBackupsScope oldWidget) =>
      backups != oldWidget.backups || library != oldWidget.library;
}
