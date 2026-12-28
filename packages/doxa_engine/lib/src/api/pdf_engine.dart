// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';

import 'types.dart';

/// The PDF engine used by the app (docs/plan/04-pdf-engine.md §5).
///
/// The PDFium implementation, `PdfiumEngine`, runs every PDFium call in one
/// worker isolate. `FakePdfEngine` (in `package:doxa_engine/testing.dart`)
/// serves UI tests without native code.
///
/// Calls with a bad handle or page index throw [PdfEngineException].
/// Problems with the file itself are reported as values ([OpenResult]).
abstract interface class PdfEngine {
  /// Returns an [OcrRaster] or [RenderSkipped].
  Future<OcrRenderResult> renderForOcr(
    DocumentHandle document,
    int pageIndex, {
    CancelToken? cancel,
  });

  Future<OcrPageStatus> classifyOcrPage(DocumentHandle document, int pageIndex);

  /// Writes a batch atomically and returns the number of pages changed.
  Future<int> writeOcr(
    DocumentHandle document,
    List<OcrPage> pages,
    Uint8List fontBytes, {
    bool replaceInvisible = false,
  });

  /// Removes Doxa's recognised text and returns the number of pages changed.
  Future<int> removeOcr(DocumentHandle document);

  /// Returns null if cancelled.
  Future<bool?> hasOcr(DocumentHandle document, {CancelToken? cancel});

  /// Opens a document. Encrypted documents need [password] (FR-FILE-003).
  Future<OpenResult> open(DocumentSource source, {String? password});

  /// Closes a document. Pending renders for it complete as
  /// [RenderSkipped] with [SkipReason.closed]. Closing twice is a no-op.
  Future<void> close(DocumentHandle document);

  /// Crop box and rotation of one page.
  Future<PageDetails> pageDetails(DocumentHandle document, int pageIndex);

  /// The document outline; empty when it has none.
  Future<List<OutlineNode>> outline(DocumentHandle document);

  /// Inserts ordinary note pages before [index], or appends at the page count.
  /// Both instances change together, and the returned info uses the new order.
  Future<DocumentInfo> insertPages(
    DocumentHandle document,
    int index,
    List<NotePage> pages,
  );

  /// Deletes a range of pages in both instances, leaving at least one page.
  Future<DocumentInfo> deletePages(
    DocumentHandle document,
    int index,
    int count,
  );

  /// Writes and verifies a full undo copy at [copyPath], then removes the
  /// given zero-based pages in both instances. At least one page must stay.
  Future<DocumentInfo> removeOriginalPages(
    DocumentHandle document,
    Iterable<int> indexes,
    String copyPath,
  );

  /// Restores both instances from an undo copy, using the open password.
  /// Outline sources now refer to the paths in the restored tree.
  Future<DocumentInfo> restoreOriginalPages(
    DocumentHandle document,
    String copyPath,
  );

  /// Sets the clockwise rotation in degrees (0, 90, 180 or 270) of the
  /// given zero-based pages in both instances (FR-UTIL-002). It is absolute,
  /// not added to the current one. Everything on the page turns with it.
  Future<DocumentInfo> rotatePages(
    DocumentHandle document,
    Map<int, int> rotations,
  );

  /// Replaces the whole pending outline (FR-BOOK-003). An empty list
  /// removes all entries on save; null cancels the pending edit.
  /// A list is unsupported on encrypted documents.
  Future<void> setOutline(DocumentHandle document, List<OutlineEntry>? entries);

  /// The link annotations of one page.
  Future<List<PageLink>> pageLinks(DocumentHandle document, int pageIndex);

  /// Renders part of a page (ADR-0005), with foreign annotations.
  Future<RenderResult> render(RenderRequest request, {CancelToken? cancel});

  /// Starts a new viewport generation for [document]. Queued renders of
  /// older generations are dropped unless their priority is
  /// [RenderPriority.keptWhenStale].
  void setGeneration(DocumentHandle document, int generation);

  /// The text layer of one page.
  Future<PageText> pageText(DocumentHandle document, int pageIndex);

  /// The annotations of one page (FR-ANNO-002), read from the editing
  /// instance (ADR-0005), in the page's `/Annots` order. Popups, links
  /// and form widgets are left out: popups belong to their markup, and
  /// links ([pageLinks]) and form fields are not study annotations.
  Future<List<Annotation>> annotations(DocumentHandle document, int pageIndex);

  /// Registers or replaces a font for text box writes across all documents.
  Future<void> addFont(String family, Uint8List bytes);

  /// Adds Doxa's text markup and ink to their pages, in the editing
  /// instance (ADR-0008). Each needs an id from `DoxaMarker.newId`. The
  /// file changes only when it is saved.
  Future<void> addAnnotations(
    DocumentHandle document,
    List<Annotation> annotations,
  );

  /// Changes the annotation with [annotation]'s id, on its page, to match
  /// it, and returns it as the page now holds it. Doxa's own annotations
  /// are rebuilt. Another app's are patched key by key: only colour,
  /// opacity, note, author and flags change, and a markup loses its
  /// appearance when its colour changes (readers draw it without one).
  /// Other changes fail with [EngineErrorKind.unsupportedEdit]. A foreign
  /// annotation without `/NM` gets one, so its id changes.
  Future<Annotation> updateAnnotation(
    DocumentHandle document,
    Annotation annotation,
  );

  /// Sets the bottom-to-top order of all Doxa annotations on this page.
  /// Foreign annotations keep their relative order and dictionaries.
  Future<void> reorderAnnotations(
    DocumentHandle document,
    int pageIndex,
    List<String> ids,
  );

  /// Deletes the annotations with [ids] from page [pageIndex], with their
  /// popups. Nothing is deleted when an id is not on the page
  /// ([EngineErrorKind.unknownAnnotation]).
  Future<void> deleteAnnotations(
    DocumentHandle document,
    int pageIndex,
    List<String> ids,
  );

  /// Saves the document with its annotation changes to [path], which may
  /// be the file it was opened from or a copy (FR-SAVE-002, FR-SAVE-005).
  /// A full save goes to a temp file next to [path], is verified by
  /// reopening it, and then replaces [path]; a [SaveFailed] leaves [path]
  /// as it was (ADR-0008). Saving rewrites the whole file, which breaks
  /// digital signatures: check [signatureCount] first.
  Future<SaveResult> save(DocumentHandle document, String path);

  /// Writes a PDF for printing to [path], with the unsaved edits
  /// (FR-SAVE-007). With [annotations] they are page content, so every
  /// printer draws them; without, only the content and the form values are
  /// left. The document itself does not change. The copy of an encrypted
  /// document is not encrypted, because the system's print dialog could not
  /// open it: keep it in private storage and delete it after printing.
  Future<SaveResult> writePrintCopy(
    DocumentHandle document,
    String path, {
    required bool annotations,
  });

  /// The number of digital signatures in the document. A save breaks them
  /// (ADR-0008), so the app warns or offers "Save a copy" first.
  Future<int> signatureCount(DocumentHandle document);

  /// Searches every page in order and streams the hits page by page.
  /// Cancelling the subscription stops the search.
  Stream<SearchHit> search(DocumentHandle document, SearchQuery query);

  /// Closes every document and stops the engine.
  Future<void> dispose();
}
