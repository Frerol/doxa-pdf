# 04 — PDF Engine

## 1. Why PDFium

See [ADR-0002](../adr/0002-pdfium-as-pdf-engine.md). In short: high rendering fidelity (it powers Chrome's viewer),
a permissive license (BSD-3-Clause / Apache-2.0) that is compatible with GPL-3.0, prebuilt binaries for every target,
and a C API covering rendering, text, annotations, forms, page objects and saving.

## 2. Getting the binaries

| Source | Use |
|---|---|
| [bblanchon/pdfium-binaries](https://github.com/bblanchon/pdfium-binaries) | Default for development and GitHub/Play/Windows/Flathub builds. Pin an exact release and verify its SHA-256 in `tools/fetch_pdfium`. |
| Built from source (`gn`/`ninja`, V8/XFA disabled) | Required for **F-Droid**, which rejects prebuilt binaries. The reproducible build script is not written yet (R5, M7). |

- Build flavour: **no V8 (no JavaScript), no XFA**. This shrinks the binary, reduces attack surface and fits NFR-SEC-002.
- `pdfium_ffi` loads `libpdfium.so` (Android/Linux) or `pdfium.dll` (Windows) bundled with the app. It never uses a system copy.
- Bindings are generated with `ffigen` from the pinned headers. A CI check fails if the generated bindings drift from the headers.

### Prior art (decided in M0)
[`pdfrx`](https://pub.dev/packages/pdfrx) (MIT) already wraps PDFium for Flutter on all target platforms. M0 chose between:
**(a)** depending on pdfrx for viewing and adding our own FFI for editing, or **(b)** owning the full binding layer.
**Decided: (b)**, with pdfrx as reference code, because annotations-off rendering, tile scheduling and write access are core to the product. `packages/pdfium_ffi` holds the bindings, and Spikes A, C and D were built on them.

## 3. Capability map

| Need | PDFium API | Gap / plan |
|---|---|---|
| Open, password | `FPDF_LoadDocument` (paths, including `/proc/self/fd/<fd>` for SAF URIs on Android) and `FPDF_LoadMemDocument64` | `FPDF_LoadCustomDocument` (read callbacks) if a provider gives no seekable descriptor |
| Render tiles | `FPDF_RenderPageBitmapWithMatrix` + clip on the render instance, with `FPDF_ANNOT`; from M2, Doxa's own annotations are hidden in memory there (ADR-0005) | Progressive render for heavy pages (`FPDF_RenderPageBitmap_Start`) |
| Foreign annotations layer | `FPDF_ANNOT` on the render instance | Decided in M0 → [ADR-0005](../adr/0005-rendering-pipeline-and-foreign-annotations.md) |
| Text, selection, search | `FPDFText_*` (chars, boxes, `FPDFText_FindStart`) | Diacritic-insensitive search done in Dart over extracted text with an index map |
| Outline, links, page labels | `FPDFBookmark_*`, `FPDFLink_*`, `FPDF_GetPageLabel` | Read only. Doxa writes the outline, and the page labels after inserting pages, itself after the full save ([ADR-0018](../adr/0018-writing-the-outline.md), [ADR-0019](../adr/0019-note-pages.md)); not in encrypted files |
| Read/write annotations | `FPDFPage_CreateAnnot`, `FPDFAnnot_AppendAttachmentPoints`, `FPDFAnnot_AddInkStroke`, `FPDFAnnot_SetStringValue`, `FPDFAnnot_SetColor`, `FPDFPage_RemoveAnnot` | `FPDFAnnot_SetAP` cannot attach resources (no Multiply); the step after the full save adds it to area highlights ([ADR-0024](../adr/0024-area-highlight-multiply.md)). Ink AP via `FPDFAnnot_AppendObject`, called last. Most text markup has no AP (§4) |
| Private keys (`/DoxaPressure`, `/NM`) | `FPDFAnnot_SetStringValue`; arrays not directly supported | Encode pressure as a compact string (base64 of quantized samples) |
| Save | `FPDF_SaveAsCopy` **full save** (flags 0), streamed to a temp file | `FPDF_INCREMENTAL` is unusable: it rewrites loaded objects and corrupts xref-stream files ([Spike C](../spikes/C-annotation-write.md)). Own incremental writer post-MVP |
| Insert note pages | `FPDFPage_New` + path objects for the pattern, `FPDFPage_Delete` for undo | Both instances reload from an in-memory copy, so an insertion costs one full save and two loads ([ADR-0019](../adr/0019-note-pages.md)) |
| Print | `FPDF_SaveAsCopy` to a temp file, with or without annotations | Android's print dialog, through `doxa_platform` |
| Remove and rotate pages | `FPDFPage_Delete`, `FPDFPage_SetRotation` | A removal is undone by loading a full copy saved before it, because `FPDF_ImportPages` loses link and outline destinations ([ADR-0026](../adr/0026-removing-pages.md)). Moving and duplicating pages: alpha 5 (#431) |
| Forms (later) | `FPDFDOC_InitFormFillEnvironment`, `FORM_*` | — |
| OCR text layer | Invisible text objects (`FPDFPageObj_CreateTextObj`, render mode 3) fitted to each word box, written on a copy of the document one page per turn, so that the pages on screen render meanwhile (#414) | Tesseract4Android runs in a Kotlin worker ([ADR-0007](../adr/0007-ocr-integration.md), [Spike D](../spikes/D-ocr.md)). Each word has a `DoxaOCR` mark, so that only Doxa's text is removed ([ADR-0027](../adr/0027-ocr-jobs.md)) |
| Encryption / compression (later) | Not supported for writing | Add qpdf (Apache-2.0) behind the same engine interface |
| Content editing (future) | `FPDFPage_*`/`FPDFPageObj_*`/`FPDFText_*` object APIs | Feasible for objects; text reflow is hard. Revisit via ADR |

## 4. Writing annotations

> **Updated by [Spike C](../spikes/C-annotation-write.md) / [ADR-0008](../adr/0008-annotation-save-strategy.md):** in the MVP, text markup is written **without** `/AP`, ink gets an AP built from page objects (`FPDFAnnot_AppendObject`, after all dictionary setters), and saves are full saves. The list below says which types have an appearance today. An appearance for every type is left to the post-MVP incremental writer.

Each Doxa-created annotation carries the ownership marker of [ADR-0005](../adr/0005-rendering-pipeline-and-foreign-annotations.md) §5:
an `/NM` of `doxa:` plus a UUID v4, and the private key `/DoxaVersion` with the text value `1` (`DoxaMarker` in `doxa_core`). Both
must be present: the prefix alone, which another app could copy, does not make an annotation Doxa's. The version goes up when what Doxa
writes changes, for example the `/DoxaPressure` encoding (one base64url character per quantised pressure, a comma between strokes).
Doxa's ink also carries `/DoxaTool` (`pen` or `highlighter`); without it, ink counts as drawn by the pen. Doxa's text markup keeps the
text it covers in `/DoxaText` (FR-MARK-010), because `/Contents` is the note that other readers show and that holds the user's note (FR-NOTE-002).

Each Doxa-created annotation includes:
- The standard keys: `/Subtype`, `/Rect`, `/C`, `/CA`, `/NM`, `/M`, `/CreationDate`, `/T` (author), `/Contents`, `/F` (Print).
- Geometry: `/QuadPoints` for markup and `/InkList` for ink.
- Doxa's own keys where the type needs them: `/DoxaShape`, `/DoxaArrowTip`, `/DoxaArrowEnds` and `/DoxaFill` (shapes as ink, ADRs 0020–0022),
  `/DoxaStamp`, `/DoxaStampRotation`, `/DoxaTextBox` ([ADR-0023](../adr/0023-text-boxes.md)), `/DoxaArea` ([ADR-0016](../adr/0016-area-highlight-appearance.md), [ADR-0024](../adr/0024-area-highlight-multiply.md)),
  `/DoxaLineStyle`, `/DoxaLineWeight` and `/DoxaColor`.
- **`/AP /N` appearance stream**, except for most text markup (`annotation_writer.dart`, `text_box_appearance.dart`):
  - Highlight, and Underline/StrikeOut/Squiggly on text that runs left to right in user space: none; readers draw them (ADR-0008).
  - Underline/StrikeOut/Squiggly on turned text: the outlines Doxa draws on screen ([ADR-0025](../adr/0025-turned-markup-lines.md)).
  - Area highlight: rounded quads with `/BM /Multiply` in an ExtGState, opacity from `/CA`; none in an encrypted file.
  - Ink and shapes drawn as ink: the outline as a filled path (highlighter: Multiply). Stamps: page objects.
  - Notes, rectangles, ellipses and text boxes: a content stream.
- Correct behaviour on **rotated pages** (`/Rotate`) and pages with a non-zero `/CropBox` origin. Both are well-known sources of misplaced annotations, and the test corpus must cover them.

Interop is checked by rendering the saved output with other readers' engines (pdf.js, MuPDF, Poppler), by hand today; doing it in CI against goldens is planned ([QA §3](06-quality-assurance.md#3-pdf-test-corpus--interoperability)).

## 5. Engine interface

Implemented in `packages/doxa_engine` (issue #46). Annotation reading arrived in #140, editing in #141 and saving in #142; outline writing, print copies and note pages in M3; removing and rotating pages and recognised text in M4.
The source of truth is `lib/src/api/pdf_engine.dart`; this is its shape:

```dart
abstract interface class PdfEngine {
  Future<OpenResult> open(DocumentSource source, {String? password});    // DocumentOpened | PasswordRequired | WrongPassword | OpenFailed
  Future<void> close(DocumentHandle document);

  Future<PageDetails> pageDetails(DocumentHandle document, int pageIndex); // crop box + rotation → PageTransform
  Future<List<OutlineNode>> outline(DocumentHandle document);
  Future<void> setOutline(DocumentHandle document, List<OutlineEntry>? entries);  // written at the next save (ADR-0018)
  Future<DocumentInfo> insertPages(DocumentHandle document, int index, List<NotePage> pages);   // both instances (ADR-0019)
  Future<DocumentInfo> deletePages(DocumentHandle document, int index, int count);              // undoes an insertion
  Future<DocumentInfo> removeOriginalPages(DocumentHandle document, Iterable<int> indexes, String copyPath); // ADR-0026
  Future<DocumentInfo> restoreOriginalPages(DocumentHandle document, String copyPath);
  Future<DocumentInfo> rotatePages(DocumentHandle document, Map<int, int> rotations);           // absolute degrees
  Future<List<PageLink>> pageLinks(DocumentHandle document, int pageIndex);

  Future<RenderResult> render(RenderRequest request, {CancelToken? cancel}); // RGBA bitmap | RenderSkipped
  void setGeneration(DocumentHandle document, int generation);            // drops stale queued renders

  Future<PageText> pageText(DocumentHandle document, int pageIndex);       // chars + boxes, cached
  Future<List<Annotation>> annotations(DocumentHandle document, int pageIndex); // editing instance; no popups, links or widgets
  Future<void> addAnnotations(DocumentHandle document, List<Annotation> annotations); // Doxa's own types
  Future<void> addFont(String family, Uint8List bytes);           // for text boxes (ADR-0023)
  Future<Annotation> updateAnnotation(DocumentHandle document, Annotation annotation); // rebuilds Doxa's, patches others'
  Future<void> deleteAnnotations(DocumentHandle document, int pageIndex, List<String> ids); // with their popups
  Future<void> reorderAnnotations(...);                           // bring forward, send back
  Future<OcrRenderResult> renderForOcr(...);                      // recognised text (ADR-0027)
  Future<OcrPageStatus> classifyOcrPage(DocumentHandle document, int pageIndex); // which text the page already has
  Future<int> writeOcr(...);                                      // a batch of pages, all or none
  Future<int> removeOcr(DocumentHandle document);                 // only what Doxa wrote
  Future<bool?> hasOcr(DocumentHandle document, {CancelToken? cancel});
  Future<SaveResult> writePrintCopy(...);                         // with or without annotations
  Future<SaveResult> save(DocumentHandle document, String path); // full save → temp → verify → rename (ADR-0008)
  Future<int> signatureCount(DocumentHandle document);            // a save breaks signatures: warn first
  Stream<SearchHit> search(DocumentHandle document, SearchQuery query);    // page by page; cancel the subscription to stop

  Future<void> dispose();
}
```

- `PdfiumEngine` runs every PDFium call in one engine isolate. Commands and replies are typed classes; a priority queue runs one job per
  event-loop turn (visible previews, visible tiles, near previews, near tiles, search pages, thumbnails, background), so cancellations
  and new generations apply before the next job. Every failure becomes a typed reply, so one bad document never stops the engine.
- Each document has a render instance (rendered with `FPDF_ANNOT`) and an editing instance loaded on demand (ADR-0005).
- Text boxes and destinations are in PDF user space; `PageDetails.transform()` maps them to the view. So are annotation quads and ink points.
- `annotations` reads the `doxa_core` model from the editing instance and changes nothing. PDFium reports no `/C` once an annotation has an
  appearance stream (most annotations from other apps), so the colour of the first painted path of the appearance stands in for it.
  A foreign annotation without `/NM` gets an id from its page and position, in memory only.
- Edits change only the editing instance (ADR-0008). Doxa's own annotations are rebuilt on every change. Another app's annotation is patched
  key by key and never rebuilt: its colour, opacity, note, author and flags can change, and a foreign markup loses its appearance when its
  colour changes, since every reader draws markup without one. A change that would need a rebuild (geometry, or the colour of an appearance
  that sets it) fails with `unsupportedEdit`, so nothing another app wrote is lost. Ink appearances are one filled outline per stroke
  (`strokeOutline` in `doxa_ink`), Multiply for the highlighter.
- `save` writes `FPDF_SaveAsCopy` (flags 0) into a hidden temp file next to the target, flushes it to disk, reopens it to check the page
  count and the annotations of every page changed since the last save, and renames it over the target. Any failure deletes the temp file and
  returns `SaveFailed` with the target untouched. Saving over the file the document was opened from also reopens its render instance there.
  On Android the target is a file in the app's cache, which the platform then writes back through SAF (#143).
- `FakePdfEngine` (`package:doxa_engine/testing.dart`) lets UI and controller tests run without native code.
