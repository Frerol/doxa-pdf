// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../library/library_database.dart';
import '../library/library_repository.dart';

/// The bookmark actions shared by the reader and its side panel.
class ReaderBookmarks {
  ReaderBookmarks(this._library, this._documentId)
    : changes = _library.watchBookmarks(_documentId);

  final LibraryRepository _library;
  final int _documentId;
  final Stream<List<BookmarkRow>> changes;

  Future<void> toggle(BuildContext context, int page, bool marked) => marked
      ? remove(context, page)
      : _write(context, () => _library.addBookmark(_documentId, page));

  Future<void> remove(BuildContext context, int page) =>
      _write(context, () => _library.deleteBookmark(_documentId, page));

  Future<void> editName(
    BuildContext context,
    int page,
    BookmarkRow? bookmark,
  ) async {
    final l10n = AppLocalizations.of(context);
    var text = bookmark?.name ?? '';
    final result = await showDialog<String>(
      context: context,
      builder: (context) {
        void save() => Navigator.of(context).pop(text.trim());
        return AlertDialog(
          title: Text(l10n.bookmarkNameTitle),
          content: TextFormField(
            initialValue: text,
            autofocus: true,
            decoration: InputDecoration(labelText: l10n.bookmarkOptionalName),
            onChanged: (value) => text = value,
            onFieldSubmitted: (_) => save(),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.cancel),
            ),
            TextButton(onPressed: save, child: Text(l10n.bookmarkSave)),
          ],
        );
      },
    );
    if (!context.mounted || result == null) return;
    final name = result.isEmpty ? null : result;
    await _write(
      context,
      () => bookmark == null
          ? _library.addBookmark(_documentId, page, name: name)
          : _library.renameBookmark(_documentId, page, name),
    );
  }

  Future<void> _write(
    BuildContext context,
    Future<void> Function() write,
  ) async {
    try {
      await write();
    } on Exception {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context).bookmarkWriteFailed),
        ),
      );
    }
  }
}
