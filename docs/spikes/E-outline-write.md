# Spike E — Writing the document outline

- **Issue:** #244 · **Date:** 2026-11-30 · **Result: GO** (see [ADR-0018](../adr/0018-writing-the-outline.md), proposed)
- **Engine:** PDFium 160.0.8179.0 (chromium/8179) through `pdfium_ffi`
- **Prototype:** `packages/pdfium_ffi/test/spike_outline_write_test.dart` on the
  [`spike/outline-write`](https://github.com/Frerol/doxa-pdf/tree/spike/outline-write) branch (not merged)
- **Readers checked:** PDFium, Poppler 24.02 (`pdfinfo`; the engine of Okular and Evince) and pypdf 6.17 in strict mode, all automated in a
  Linux container. Not checked: pdf.js, Acrobat, a commercial Android reader, the reference tablet.

## Question
FR-BOOK-003 asks to add, rename, move and delete outline entries, written to the PDF. PDFium reads outlines (`FPDFBookmark_*`) but has no
call that creates or changes one, nor any call that writes an arbitrary dictionary into the catalog. Can Doxa write an outline anyway,
without `FPDF_INCREMENTAL` (forbidden by ADR-0008) and without its own full PDF writer?

## What was tried
1. Load a corpus file and save it with `FPDF_SaveAsCopy`, flags 0, as Doxa saves today.
2. Look at what PDFium wrote.
3. In Dart, append one update section to those bytes: the outline objects (UTF-16 titles, `/Parent`, `/Prev`, `/Next`, `/First`,
   `/Last`, `/Count`, `/Dest [page /Fit]`), a new copy of the catalog with `/Outlines`, a classic xref subsection for them and a trailer
   with `/Prev`.
4. Open the result with PDFium and read the outline back.
5. Save that document again with `FPDF_SaveAsCopy`, flags 0 ("folding"), and read the outline back once more.

Files: `annotated-acrobat.pdf` and `rtl-cjk.pdf` (xref streams and object streams in the original), `navigation.pdf` (already has an
outline, which the new one replaced), `many-pages.pdf` (1001 pages) and `two-column-article.pdf`. Titles had accents, an em dash and
typographic quotes; entries were nested two levels deep.

## Results
| File | Original | After PDFium full save | Outline after the append | After folding |
|---|---|---|---|---|
| annotated-acrobat | xref stream + object streams, 2 updates | classic table, no object streams | read by PDFium, Poppler, pypdf | one `%%EOF`, outline kept |
| rtl-cjk | xref stream + object streams | classic table, no object streams | read by all three | one `%%EOF`, outline kept |
| navigation | classic, has an outline | classic | ours replaces the old one | outline kept |
| many-pages (1001 p.) | classic | classic | entries on pages 0, 1, 2, 1000 | outline kept, 1001 pages |
| two-column-article | classic | classic | read by all three | outline kept |

- **PDFium's full save always writes a classic xref table and plain objects**, whatever the original used. The catalog and the page tree
  are then plain text that Dart can read and copy. An old xref stream can stay in the saved file as an unused object; the second full save
  drops it.
- **The folding save leaves a normal file:** one `%%EOF`, one xref table, no update section. PDFium writes the outline it read, so the
  result does not depend on readers handling incremental updates.
- **Size:** the outline adds what it holds (about 0.75 KB for four entries); folding adds nothing else.
- Poppler and pypdf in strict mode read every intermediate and final file without warnings, with the same titles, levels and pages as
  PDFium.

## Limits found
- **Encrypted documents:** appended strings would be written in clear text in an encrypted file. Outline editing must be refused for
  encrypted documents, or the writer must encrypt them (not tried).
- **Finding objects:** the prototype finds objects with regular expressions over the whole file. A real writer must read the xref table
  PDFium wrote (offsets) and parse single objects: a full-text scan is slow on large books and fragile.
- **Unknown keys of existing entries** (`/C`, `/F`, `/SE`, actions other than `/Dest`) are not kept when the outline is rebuilt from
  PDFium's read API. The writer must copy the existing entry dictionaries and change only the keys it edits.
- **Destinations:** only `/Fit` was written. Entries that point inside a page need `/XYZ left top zoom` in page coordinates.

## Verdict
GO. The outline can be written as a post-step of the existing full save, folded by a second full save, with no incremental update left in
the file and no new dependency. The cost is a small object reader/writer in Dart, limited to what PDFium's full save produces.
