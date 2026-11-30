// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:doxa_platform/doxa_platform.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../library/document_identity.dart';
import '../library/library_repository.dart';
import '../library/original_backups.dart';

/// Why an original could not be put back.
enum RestoreRefusal { open, missing }

/// Writes [backup] over its document's file and gives the library row the
/// original's identity (FR-SAVE-006). A document open in a tab is refused:
/// the reader would keep editing the replaced version.
///
/// A content URI is written through [saves], which verifies the bytes it
/// wrote (SHA-256); a file is replaced atomically next to itself.
Future<RestoreRefusal?> restoreOriginal(
  OriginalBackup backup,
  LibraryRepository library, {
  PdfSaves? saves,
}) async {
  final document = await library.documentById(backup.documentId);
  final uri = document?.uri;
  if (document == null || uri == null) return RestoreRefusal.missing;
  final (:documents, active: _) = await library.openTabs();
  if (documents.any((d) => d.id == document.id)) return RestoreRefusal.open;
  final location = Uri.parse(uri);
  if (location.scheme == 'content') {
    if (saves == null) return RestoreRefusal.missing;
    await saves.writeBack(uri, backup.path);
  } else {
    final target = File(location.toFilePath());
    final temp = File('${target.path}.doxa-restore');
    await File(backup.path).copy(temp.path);
    await temp.rename(target.path);
  }
  await library.restoredOriginal(
    document.id,
    await documentIdentity(backup.path),
  );
  return null;
}

/// The originals Doxa kept (FR-SAVE-006): each document's name, size and
/// date, to put back over the document, save as a copy, or delete.
class OriginalsPage extends StatefulWidget {
  const OriginalsPage({
    super.key,
    required this.backups,
    required this.library,
    this.saves,
  });

  final OriginalBackups backups;
  final LibraryRepository? library;

  /// For content URIs (Android); none elsewhere.
  final PdfSaves? saves;

  @override
  State<OriginalsPage> createState() => _OriginalsPageState();
}

class _OriginalsPageState extends State<OriginalsPage> {
  late Future<List<(OriginalBackup, String)>> _entries = _load();

  Future<List<(OriginalBackup, String)>> _load() async {
    final all = await widget.backups.list();
    return [
      for (final backup in all)
        (
          backup,
          (await widget.library?.documentById(backup.documentId))
                  ?.displayName ??
              '#${backup.documentId}',
        ),
    ];
  }

  void _reload() => setState(() => _entries = _load());

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _restore(OriginalBackup backup, String name) async {
    final l10n = AppLocalizations.of(context);
    final library = widget.library;
    if (library == null) return;
    if (!await _confirm(
      l10n.originalRestore,
      l10n.originalRestorePrompt(name),
      l10n.originalRestore,
    )) {
      return;
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final refusal = await restoreOriginal(
        backup,
        library,
        saves: widget.saves,
      );
      messenger.showSnackBar(
        SnackBar(
          content: Text(switch (refusal) {
            null => l10n.originalRestored(name),
            RestoreRefusal.open => l10n.originalRestoreOpen,
            RestoreRefusal.missing => l10n.originalRestoreMissing,
          }),
        ),
      );
    } on Object catch (error) {
      debugPrint('Doxa: cannot restore the original: $error');
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.originalRestoreFailed)),
      );
    }
  }

  Future<void> _saveCopy(OriginalBackup backup, String name) async {
    final saves = widget.saves;
    if (saves == null) return;
    try {
      await saves.saveCopy(backup.path, name);
    } on Object catch (error) {
      debugPrint('Doxa: cannot save the original: $error');
    }
  }

  Future<void> _delete(OriginalBackup backup, String name) async {
    final l10n = AppLocalizations.of(context);
    if (!await _confirm(
      l10n.originalDelete,
      l10n.originalDeletePrompt(name),
      l10n.originalDelete,
    )) {
      return;
    }
    await widget.backups.delete(backup.documentId);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    return Scaffold(
      appBar: AppBar(title: Text(l10n.originalsTitle)),
      body: FutureBuilder(
        future: _entries,
        builder: (context, snapshot) {
          final entries = snapshot.data;
          if (entries == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (entries.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(l10n.originalsEmpty, textAlign: TextAlign.center),
              ),
            );
          }
          return ListView(
            children: [
              for (final (backup, name) in entries)
                ListTile(
                  key: ValueKey('original-${backup.documentId}'),
                  title: Text(name, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    '${_size(backup.size)} · '
                    '${DateFormat.yMMMd(locale).add_Hm().format(backup.kept)}',
                  ),
                  trailing: PopupMenuButton<String>(
                    onSelected: (action) => unawaited(switch (action) {
                      'restore' => _restore(backup, name),
                      'copy' => _saveCopy(backup, name),
                      _ => _delete(backup, name),
                    }),
                    itemBuilder: (context) => [
                      if (widget.library != null)
                        PopupMenuItem(
                          value: 'restore',
                          child: Text(l10n.originalRestore),
                        ),
                      if (widget.saves != null)
                        PopupMenuItem(
                          value: 'copy',
                          child: Text(l10n.originalSaveCopy),
                        ),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text(l10n.originalDelete),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  static String _size(int bytes) => bytes >= 1024 * 1024
      ? '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB'
      : '${(bytes / 1024).ceil()} KB';
}
