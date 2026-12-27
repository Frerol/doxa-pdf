# ADR-0018 — Writing the document outline after PDFium's full save

- **Status:** Accepted (maintainer decision 2026-12-27)
- **Date:** 2026-11-30

## Context

FR-BOOK-003 (alpha 3, #244) lets the user add, rename, move and delete outline entries, written to the PDF. Bookmarks (FR-BOOK-001) may
later be written as outline entries too.

PDFium reads outlines but cannot write them: it has no outline API and no call that sets an arbitrary dictionary in the catalog.
[ADR-0008](0008-annotation-save-strategy.md) forbids incremental saves (`FPDF_INCREMENTAL` bloats files and corrupts xref-stream PDFs), and
[ADR-0002](0002-pdfium-as-pdf-engine.md) keeps PDFium as the only PDF engine.

[Spike E](../spikes/E-outline-write.md) found that PDFium's full save (`FPDF_SaveAsCopy`, flags 0) always writes a classic xref table and
plain objects, even for files that used xref and object streams. Dart can then append an outline and a new catalog to those bytes, and a
second full save by PDFium folds them into a normal file. PDFium, Poppler and pypdf (strict) read the result in every corpus case tried.

## Decision

1. **A post-step of the save.** When the outline changed, the engine saves the editing instance to memory as today, then a pure Dart
   `OutlineWriter` (in `doxa_engine`) appends one update to those bytes:
   - the outline items, each written from the entry's existing dictionary when there is one, so unknown keys (`/C`, `/F`, `/SE`, actions)
     are kept and only the edited keys change;
   - a copy of the catalog with `/Outlines` pointing at the new root (or without `/Outlines` when the outline is now empty);
   - a classic xref section and a trailer with `/Prev`, the same `/Size` rule, `/Info` and `/ID`.
2. **Folding.** The engine loads those bytes as the fresh editing instance (as [ADR-0015](0015-fresh-editing-instance-before-save.md)
   already does) and saves it with the normal full save, temporary file, verification and atomic replace. The file on disk never holds an
   update section.
3. **Reading objects.** `OutlineWriter` locates objects through the xref table PDFium wrote, never by scanning the file, and parses only
   the objects it needs (catalog, page tree, outline items). If the bytes are not what PDFium's full save produces (an xref stream, an
   object stream, a parse error), it refuses and the save reports that the outline could not be written; the rest of the save is not
   affected.
4. **Encrypted documents.** Outline editing is not offered for encrypted documents until the writer can encrypt strings.
5. **Destinations.** Entries point to a page with `/XYZ left top null` (keep the zoom), in the page's user space; `/Fit` when no
   position is known.
6. **Undo and the journal.** Outline edits are commands in the annotation session ([ADR-0013](0013-annotation-journal-and-autosave.md)),
   journalled and undone like annotation edits; the engine keeps the edited outline in memory until the save.

## Consequences

- FR-BOOK-003 becomes possible without a new engine or dependency, and bookmarks can later be written as outline entries.
- A save with an outline change costs one more write to memory, one load and the Dart step: about a second more on a large book, and two
  copies of the file in memory for a moment, as with ADR-0015.
- Doxa owns a small PDF object reader/writer, limited to PDFium's full-save output. It needs tests on the corpus, fuzzed inputs and the
  interop targets (pdf.js, Acrobat, a commercial Android reader), still to be checked.
- If a later PDFium release writes object streams in full saves, the writer refuses (decision 3) and the outline edit fails visibly
  instead of corrupting the file; the spike test catches this on a PDFium update.

## Alternatives considered

- **An incremental update left in the file:** simpler (no folding), but against ADR-0008: files grow with every edit and some readers
  handle mixed xref sections badly.
- **A patched PDFium with an outline API:** clean, but Doxa uses prebuilt PDFium binaries (`tools/pdfium.lock`); building and
  maintaining a fork for Android, Linux and Windows is far more work and risk.
- **A full PDF writer in Dart:** rewrites everything, duplicates PDFium and risks breaking documents PDFium saves correctly.
- **Keeping the outline in the app database only:** no PDF change, but edits would not reach other readers, against FR-BOOK-003 and the
  "PDF is the source of truth" principle.
