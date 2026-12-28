// SPDX-License-Identifier: GPL-3.0-or-later

/// Messages between `PdfiumEngine` and its engine isolate. Both sides run
/// the same program, so these plain classes are sent as they are.
library;

import 'dart:isolate';
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';

import '../api/types.dart';

/// Client → engine. [id] matches replies to requests.
sealed class EngineCommand {
  const EngineCommand(this.id);
  final int id;
}

final class OpenCommand extends EngineCommand {
  const OpenCommand(super.id, this.source, this.password);
  final DocumentSource source;
  final String? password;
}

final class CloseCommand extends EngineCommand {
  const CloseCommand(super.id, this.documentId);
  final int documentId;
}

enum QueryKind {
  pageDetails,
  outline,
  pageLinks,
  pageText,
  annotations,
  signatureCount,
}

final class QueryCommand extends EngineCommand {
  const QueryCommand(super.id, this.kind, this.documentId, [this.pageIndex]);
  final QueryKind kind;
  final int documentId;
  final int? pageIndex;
}

enum OcrOperation { render, classify, write, remove, hasText }

final class OcrCommand extends EngineCommand {
  const OcrCommand(
    super.id,
    this.documentId,
    this.operation, {
    this.pageIndex,
    this.pages = const [],
    this.fontBytes,
    this.replaceInvisible = false,
  });

  final int documentId;
  final OcrOperation operation;
  final int? pageIndex;
  final List<OcrPage> pages;
  final Uint8List? fontBytes;
  final bool replaceInvisible;
}

final class AddFontCommand extends EngineCommand {
  const AddFontCommand(super.id, this.family, this.bytes);
  final String family;
  final Uint8List bytes;
}

/// Changes annotations in the editing instance (ADR-0008).
final class EditCommand extends EngineCommand {
  const EditCommand(super.id, this.documentId, this.edit);
  final int documentId;
  final AnnotationEdit edit;
}

sealed class AnnotationEdit {
  const AnnotationEdit();
}

final class AddAnnotationsEdit extends AnnotationEdit {
  const AddAnnotationsEdit(this.annotations);
  final List<Annotation> annotations;
}

final class UpdateAnnotationEdit extends AnnotationEdit {
  const UpdateAnnotationEdit(this.annotation);
  final Annotation annotation;
}

final class DeleteAnnotationsEdit extends AnnotationEdit {
  const DeleteAnnotationsEdit(this.pageIndex, this.ids);
  final int pageIndex;
  final List<String> ids;
}

final class ReorderAnnotationsEdit extends AnnotationEdit {
  const ReorderAnnotationsEdit(this.pageIndex, this.ids);
  final int pageIndex;
  final List<String> ids;
}

final class PageEditCommand extends EngineCommand {
  const PageEditCommand(super.id, this.documentId, this.edit);
  final int documentId;
  final PageEdit edit;
}

sealed class PageEdit {
  const PageEdit(this.index);
  final int index;
}

final class InsertPagesEdit extends PageEdit {
  const InsertPagesEdit(super.index, this.pages);
  final List<NotePage> pages;
}

final class DeletePagesEdit extends PageEdit {
  const DeletePagesEdit(super.index, this.count);
  final int count;
}

final class RemoveOriginalPagesEdit extends PageEdit {
  RemoveOriginalPagesEdit(Iterable<int> indexes, this.copyPath)
    : indexes = indexes.toSet().toList()..sort(),
      super(0);

  final List<int> indexes;
  final String copyPath;
}

final class RestoreOriginalPagesEdit extends PageEdit {
  const RestoreOriginalPagesEdit(this.copyPath) : super(0);

  final String copyPath;
}

/// Sets the rotation in degrees of pages, by index.
final class RotatePagesEdit extends PageEdit {
  const RotatePagesEdit(this.rotations) : super(0);

  final Map<int, int> rotations;
}

final class SetOutlineCommand extends EngineCommand {
  const SetOutlineCommand(super.id, this.documentId, this.entries);
  final int documentId;
  final List<OutlineEntry>? entries;
}

/// Writes a flattened copy to [path] for printing (FR-SAVE-007).
final class PrintCopyCommand extends EngineCommand {
  const PrintCopyCommand(
    super.id,
    this.documentId,
    this.path,
    this.annotations,
  );

  final int documentId;
  final String path;
  final bool annotations;
}

/// Saves the editing instance to [path] (ADR-0008).
final class SaveCommand extends EngineCommand {
  const SaveCommand(super.id, this.documentId, this.path);
  final int documentId;
  final String path;
}

final class RenderCommand extends EngineCommand {
  const RenderCommand(super.id, this.request);
  final RenderRequest request;
}

final class SearchCommand extends EngineCommand {
  const SearchCommand(super.id, this.documentId, this.query);
  final int documentId;
  final SearchQuery query;
}

/// Cancels request [id] (a render or a search). No reply for searches.
final class CancelCommand extends EngineCommand {
  const CancelCommand(super.id);
}

/// Sets the viewport generation of a document. Has no reply.
final class GenerationCommand extends EngineCommand {
  const GenerationCommand(this.documentId, this.generation) : super(0);
  final int documentId;
  final int generation;
}

final class ShutdownCommand extends EngineCommand {
  const ShutdownCommand(super.id);
}

/// Engine → client.
sealed class EngineReply {
  const EngineReply(this.id);
  final int id;
}

final class ValueReply extends EngineReply {
  const ValueReply(super.id, this.value);
  final Object? value;
}

final class ErrorReply extends EngineReply {
  const ErrorReply(super.id, this.kind, this.message);
  final EngineErrorKind kind;
  final String message;
}

final class RenderReply extends EngineReply {
  const RenderReply(super.id, this.pixels);
  final RenderedPixels pixels;
}

final class SkippedReply extends EngineReply {
  const SkippedReply(super.id, this.reason);
  final SkipReason reason;
}

final class SearchHitsReply extends EngineReply {
  const SearchHitsReply(super.id, this.hits);
  final List<SearchHit> hits;
}

final class SearchDoneReply extends EngineReply {
  const SearchDoneReply(super.id);
}

/// Sent once at start-up: the port for commands, or why the engine could
/// not start (for example, PDFium is missing).
final class EngineReady {
  const EngineReady(this.commands);
  final SendPort commands;
}

final class EngineStartFailed {
  const EngineStartFailed(this.message);
  final String message;
}

/// Rendered pixels moved between isolates without a copy.
final class RenderedPixels {
  const RenderedPixels(this.width, this.height, this.data);
  final int width;
  final int height;
  final TransferableTypedData data;

  RenderedBitmap materialize() =>
      RenderedBitmap(width, height, data.materialize().asUint8List());
}
