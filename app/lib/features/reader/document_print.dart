// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:doxa_platform/doxa_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import 'annotation_session.dart';

/// Where print copies wait for the system's print dialog. The copy of a
/// protected PDF has no password, so this stays in the app's private cache
/// and is emptied when the app starts and before each print.
Directory _copies(String cache) => Directory('$cache/print');

/// Deletes the copies an interrupted print left behind.
Future<void> clearPrintCopies(String cache) async {
  try {
    final copies = _copies(cache);
    if (copies.existsSync()) await copies.delete(recursive: true);
  } on FileSystemException catch (error) {
    debugPrint('Doxa: cannot delete the print copies: $error');
  }
}

/// Asks whether to print the annotations; null when cancelled.
Future<bool?> askPrintAnnotations(BuildContext context) => showDialog<bool>(
  context: context,
  builder: (context) {
    final l10n = AppLocalizations.of(context);
    return SimpleDialog(
      title: Text(l10n.print),
      children: [
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, true),
          child: Text(l10n.printWithAnnotations),
        ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.printWithoutAnnotations),
        ),
      ],
    );
  },
);

/// Prints the document as it is on screen, saved or not (FR-SAVE-007).
/// [stillOpen] is asked once the copy is ready: preparing a long document
/// takes a while, and the user may have left it.
Future<void> printDocument(
  AnnotationSession session, {
  required PdfPrinting printing,
  required String cache,
  required bool annotations,
  required bool Function() stillOpen,
}) async {
  await clearPrintCopies(cache);
  final directory = await _copies(cache).create(recursive: true);
  final copy = File('${directory.path}/document.pdf');
  var handedOver = false;
  try {
    await session.writePrintCopy(copy.path, annotations: annotations);
    if (!stillOpen()) return;
    await printing.printPdf(copy.path, session.displayName);
    // The platform deletes it when the dialog finishes.
    handedOver = true;
  } finally {
    if (!handedOver) await clearPrintCopies(cache);
  }
}
