// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/icons/tabler_icons.g.dart';
import 'annotation_session.dart';

enum OcrScope { page, document }

/// "⋮ › Recognise text…": this page or the whole document (FR-UTIL-001).
Future<OcrScope?> showOcrScopeDialog(BuildContext context, String page) =>
    showDialog<OcrScope>(
      context: context,
      builder: (context) {
        final l10n = AppLocalizations.of(context);
        Widget option(OcrScope scope, String title, String subtitle) =>
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              title: Text(title),
              subtitle: Text(subtitle),
              onTap: () => Navigator.pop(context, scope),
            );
        return SimpleDialog(
          title: Text(l10n.ocrRecognise),
          children: [
            option(OcrScope.page, l10n.ocrThisPage, page),
            option(
              OcrScope.document,
              l10n.ocrWholeDocument,
              l10n.ocrWholeDocumentHint,
            ),
          ],
        );
      },
    );

/// Asks before recognised text is replaced or removed.
Future<bool> confirmOcrChange(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppLocalizations.of(context).cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// What to say when [job] ends.
String ocrEndText(AppLocalizations l10n, OcrJob job) {
  final written = job.pagesWritten;
  return switch (job.state) {
    OcrJobState.cancelled =>
      written == 0 ? l10n.ocrCancelled : l10n.ocrCancelledKept(written),
    OcrJobState.failed =>
      written == 0 ? l10n.ocrFailed : l10n.ocrStoppedKept(written),
    _ when job.pagesFailed > 0 =>
      written == 0
          ? l10n.ocrFailed
          : '${l10n.ocrDone(written)} ${l10n.ocrUnread(job.pagesFailed)}',
    _ when written > 0 => l10n.ocrDone(written),
    _ when job.pagesDone > 0 => l10n.ocrNothingFound,
    _ => l10n.ocrAllHaveText,
  };
}

/// The thin strip over the page while a job runs (ADR-0027): how far it is,
/// and Cancel.
class OcrProgressStrip extends StatefulWidget {
  const OcrProgressStrip({super.key, required this.job});

  final OcrJob job;

  @override
  State<OcrProgressStrip> createState() => _OcrProgressStripState();
}

class _OcrProgressStripState extends State<OcrProgressStrip> {
  bool _cancelling = false;

  @override
  void didUpdateWidget(OcrProgressStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.job != oldWidget.job) _cancelling = false;
  }

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    return ListenableBuilder(
      listenable: job,
      builder: (context, _) {
        if (!job.isActive) return const SizedBox.shrink();
        final l10n = AppLocalizations.of(context);
        final scheme = Theme.of(context).colorScheme;
        final past = job.pagesDone + job.pagesSkipped + job.pagesFailed;
        final total = past + job.pagesToDo;
        final text = total <= 1
            ? l10n.ocrProgressPage
            : l10n.ocrProgress(past < total ? past + 1 : total, total);
        return Material(
          key: const ValueKey('ocr-strip'),
          color: scheme.surfaceContainerHigh,
          elevation: 2,
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 12, right: 4),
                child: Row(
                  children: [
                    const Icon(TablerIcons.textRecognition, size: 20),
                    const SizedBox(width: 8),
                    Expanded(child: Text(text)),
                    TextButton(
                      onPressed: _cancelling
                          ? null
                          : () {
                              setState(() => _cancelling = true);
                              job.cancel();
                            },
                      child: Text(l10n.cancel),
                    ),
                  ],
                ),
              ),
              ExcludeSemantics(
                child: LinearProgressIndicator(
                  minHeight: 3,
                  value: total <= 1 ? null : past / total,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
