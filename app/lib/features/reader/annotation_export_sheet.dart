// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_platform/doxa_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import 'reader_controller.dart';

/// The outline as export sections, in document order: entries that point
/// to a page of this document, with their depth.
List<ExportSection> exportSections(List<OutlineNode> outline) {
  final sections = <ExportSection>[];
  void visit(List<OutlineNode> nodes, int level) {
    for (final node in nodes) {
      if (node.target case GoToTarget(:final destination)) {
        sections.add((
          title: node.title,
          page: destination.pageIndex,
          level: level,
        ));
      }
      visit(node.children, level + 1);
    }
  }

  visit(outline, 0);
  return sections;
}

/// The document's name without a `.pdf` extension, for the export's title
/// and file name.
String exportTitle(String displayName) =>
    displayName.replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), '');

/// What an export is made from: the annotations to export, the outline
/// as sections, and the page labels.
typedef ExportSource = ({
  List<Annotation> annotations,
  List<ExportSection> sections,
  String Function(int page) pageLabel,
});

/// The export source of [controller]'s document: every annotation the
/// review panel lists, loading pages not loaded yet, or [only].
Future<ExportSource> exportSourceOf(
  ReaderController controller, {
  List<Annotation>? only,
}) async {
  if (only == null) await controller.loadAllAnnotations();
  final outline = await controller.engine.outline(controller.document);
  return (
    annotations: only ?? controller.annotations.all.where(isReviewed).toList(),
    sections: exportSections(outline),
    pageLabel: controller.pageLabel,
  );
}

/// Opens the sheet that exports the document's highlights and notes as
/// Markdown or plain text, then shares or saves them (FR-ANNO-005). With
/// [only], it exports those annotations (the review panel's selection).
Future<void> showAnnotationExportSheet(
  BuildContext context, {
  required ReaderController controller,
  required PdfSaves saves,
  required String displayName,
  required Future<String> Function() cacheDirectory,
  List<Annotation>? only,
  Map<int, String> colourLabels = const {},
}) {
  final messenger = ScaffoldMessenger.of(context);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: AnnotationExportSheet(
        source: exportSourceOf(controller, only: only),
        saves: saves,
        displayName: displayName,
        cacheDirectory: cacheDirectory,
        selection: only?.length,
        colourLabels: colourLabels,
        messenger: messenger,
      ),
    ),
  );
}

class AnnotationExportSheet extends StatefulWidget {
  const AnnotationExportSheet({
    super.key,
    required this.source,
    required this.saves,
    required this.displayName,
    required this.cacheDirectory,
    required this.messenger,
    this.selection,
    this.colourLabels = const {},
  });

  final Future<ExportSource> source;
  final PdfSaves saves;
  final String displayName;
  final Future<String> Function() cacheDirectory;

  /// Says whether the export was saved or failed, after the sheet closes.
  final ScaffoldMessengerState messenger;

  /// How many annotations were selected, when the export is of a
  /// selection.
  final int? selection;
  final Map<int, String> colourLabels;

  @override
  State<AnnotationExportSheet> createState() => _AnnotationExportSheetState();
}

class _AnnotationExportSheetState extends State<AnnotationExportSheet> {
  var _markdown = true;
  var _bySection = true;
  var _includeInk = false;

  /// The colours to export, 0xRRGGBB; all when null.
  Set<int>? _colours;
  var _busy = false;

  AnnotationExport _export(ExportSource source) {
    final l10n = AppLocalizations.of(context);
    return AnnotationExport(
      title: exportTitle(widget.displayName),
      annotations: source.annotations,
      pageLabel: source.pageLabel,
      sections: source.sections,
      colourLabels: widget.colourLabels,
      strings: ExportStrings(
        page: l10n.exportPage,
        pageReference: l10n.exportPageReference,
        handwriting: l10n.exportHandwriting,
      ),
    );
  }

  ExportOptions get _options => ExportOptions(
    bySection: _bySection,
    includeInk: _includeInk,
    colours: _colours,
  );

  String _text(AnnotationExport export) =>
      _markdown ? export.markdown(_options) : export.plainText(_options);

  Future<void> _share(AnnotationExport export) async {
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      await widget.saves.shareText(_text(export), subject: export.title);
      if (mounted) Navigator.of(context).pop();
    } on Object catch (error) {
      debugPrint('Doxa: cannot share the annotations: $error');
      widget.messenger.showSnackBar(SnackBar(content: Text(l10n.exportFailed)));
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(AnnotationExport export) async {
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    final extension = _markdown ? 'md' : 'txt';
    final staging = await Directory(await widget.cacheDirectory())
        .createTemp('annotation-export-');
    try {
      final file = File('${staging.path}/export.$extension');
      await file.writeAsString(_text(export));
      final saved = await widget.saves.saveFileCopy(
        file.path,
        '${export.title}.$extension',
        _markdown ? 'text/markdown' : 'text/plain',
      );
      if (saved != null) {
        widget.messenger.showSnackBar(
          SnackBar(content: Text(l10n.exportSaved)),
        );
        if (mounted) Navigator.of(context).pop();
        return;
      }
    } on Object catch (error) {
      debugPrint('Doxa: cannot save the annotations: $error');
      widget.messenger.showSnackBar(SnackBar(content: Text(l10n.exportFailed)));
    } finally {
      try {
        await staging.delete(recursive: true);
      } on FileSystemException {
        // A leftover cache folder does not change the result.
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return FutureBuilder(
      future: widget.source,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.fromLTRB(20, 8, 20, 32),
            child: LinearProgressIndicator(),
          );
        }
        final source = snapshot.data;
        if (source == null) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            child: Text(l10n.exportFailed),
          );
        }
        final sections = source.sections;
        final export = _export(source);
        final count = export.count(_options);
        final colours = reviewFacets(source.annotations).colours;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.exportAnnotations,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (widget.selection case final selected?)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(l10n.exportSelection(selected)),
                ),
              const SizedBox(height: 16),
              SegmentedButton<bool>(
                key: const ValueKey('export-format'),
                segments: [
                  ButtonSegment(
                    value: true,
                    label: Text(l10n.exportFormatMarkdown),
                  ),
                  ButtonSegment(
                    value: false,
                    label: Text(l10n.exportFormatText),
                  ),
                ],
                selected: {_markdown},
                onSelectionChanged: (v) => setState(() => _markdown = v.first),
              ),
              if (sections.isNotEmpty) ...[
                const SizedBox(height: 12),
                SegmentedButton<bool>(
                  key: const ValueKey('export-grouping'),
                  segments: [
                    ButtonSegment(
                      value: true,
                      label: Text(l10n.exportBySection),
                    ),
                    ButtonSegment(value: false, label: Text(l10n.exportByPage)),
                  ],
                  selected: {_bySection},
                  onSelectionChanged: (v) =>
                      setState(() => _bySection = v.first),
                ),
              ],
              SwitchListTile(
                key: const ValueKey('export-ink'),
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.exportIncludeInk),
                value: _includeInk,
                onChanged: (v) => setState(() => _includeInk = v),
              ),
              if (colours.length > 1) ...[
                Text(
                  l10n.exportColours,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final rgb in colours)
                      FilterChip(
                        key: ValueKey('export-colour-$rgb'),
                        avatar: Container(
                          width: 16,
                          height: 16,
                          decoration: BoxDecoration(
                            color: Color(0xFF000000 | rgb),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Theme.of(context).colorScheme.outline,
                            ),
                          ),
                        ),
                        label: Text(
                          widget.colourLabels[rgb] ??
                              '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}',
                        ),
                        selected: _colours?.contains(rgb) ?? true,
                        onSelected: (on) => setState(() {
                          final next = {...(_colours ?? colours)}..remove(rgb);
                          if (on) next.add(rgb);
                          _colours = next.length == colours.length
                              ? null
                              : next;
                        }),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              if (count == 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    l10n.exportNothing,
                    key: const ValueKey('export-nothing'),
                  ),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    key: const ValueKey('export-save'),
                    onPressed: count == 0 || _busy
                        ? null
                        : () => unawaited(_save(export)),
                    child: Text(l10n.exportSave),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(
                    key: const ValueKey('export-share'),
                    onPressed: count == 0 || _busy
                        ? null
                        : () => unawaited(_share(export)),
                    child: Text(l10n.exportShare),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
