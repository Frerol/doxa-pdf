// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart' show stampTextFitsStandardFont;
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';

/// The longest text a custom stamp takes: a stamp is a short word or two.
const stampTextMaxLength = 30;

/// Asks for the text of a new text stamp (FR-NOTE-006); null when
/// cancelled. The text is trimmed, not blank, and one the stamp's font
/// (Helvetica-Bold, ADR-0020) can write.
Future<String?> askStampText(BuildContext context) => showDialog<String>(
  context: context,
  builder: (_) => const StampTextDialog(),
);

class StampTextDialog extends StatefulWidget {
  const StampTextDialog({super.key});

  @override
  State<StampTextDialog> createState() => _StampTextDialogState();
}

class _StampTextDialogState extends State<StampTextDialog> {
  final _text = TextEditingController();

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  String get _trimmed => _text.text.trim();

  bool get _fits => stampTextFitsStandardFont(_trimmed);

  bool get _valid => _trimmed.isNotEmpty && _fits;

  void _done() {
    if (_valid) Navigator.of(context).pop(_trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final material = MaterialLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.stampNewTitle),
      content: TextField(
        key: const ValueKey('stamp-text-field'),
        controller: _text,
        autofocus: true,
        maxLength: stampTextMaxLength,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(
          hintText: l10n.stampNewHint,
          errorText: _fits ? null : l10n.stampTextUnsupported,
          errorMaxLines: 3,
        ),
        onSubmitted: (_) => _done(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(material.cancelButtonLabel),
        ),
        TextButton(
          key: const ValueKey('stamp-text-add'),
          onPressed: _valid ? _done : null,
          child: Text(l10n.stampNewAdd),
        ),
      ],
    );
  }
}
