# ADR-0027 — OCR jobs: batches, and recognised text that can be removed

- **Status:** Accepted (maintainer decision 2026-12-28)
- **Date:** 2026-12-28
- Amends [ADR-0007](0007-ocr-integration.md), decisions 3.4, 4 and 5. Its engine, models and pipeline stay.

## Context

ADR-0007 chose Tesseract4Android and says that a job is saved as a whole and that a cancelled job publishes nothing. At about 2.2 s per dense
page (Spike D), a scanned book of 500 pages takes some 18 minutes, and a cancel or a kill near the end would lose all of it.

Recognised text changes nothing visible, so "Undo" would be a step whose effect the user cannot see. Yet they need a way to take it out, and
Doxa must never remove text it did not write.

Measured with the pinned PDFium 160.0.8179.0 on Linux, with 11 invisible words on `scanned-300.pdf` and `rotated-pages.pdf`:

- A content mark (`FPDFPageObj_AddMark`) on each text object survives a full save. Removing the marked objects after reloading left the other
  objects and the original text as they were, and page 1 looked the same, pixel for pixel, before, with the text and after its removal.
- With the app's Noto Serif embedded through `FPDFText_LoadFont`, PDFium read back accents, Greek, Cyrillic, typographic quotes and dashes.
  U+2264 (≤) came back empty.
- That font added about 257 KB to the file, and again each time it was loaded: a book saved in 25 batches would carry it 25 times.

## Decision

1. **Starting it.** "⋮ › Recognise text…" offers this page or the whole document. The message about a page without text (FR-TEXT-007) offers
   it too. It never starts by itself. Recognising the pages selected in the thumbnail grid can come later.
2. **While it runs,** a thin strip in the reader shows the page count and Cancel. Reading and annotating go on.
3. **When the app leaves the screen,** the job pauses, and it goes on when the app is back. Running in the background, which on Android needs a
   foreground service with a notification, is left for the betas. A job is not resumed after the app is closed: starting it again skips the
   pages that already have text.
4. **Batches.** The words go into the document in batches of 20 pages, or fewer at the end. Cancel stops the recognition at once, drops the
   unfinished batch and keeps the ones before it.
   - With autosave on, each batch is saved like any other edit (ADR-0008, ADR-0013).
   - With autosave off, and for read-only and signed files, batches wait as unsaved changes for Save or "Save a copy". Doxa does not save
     the user's annotations earlier than they asked. The journal does not hold recognised text: after a crash those pages are recognised again.
5. **Which pages.** For the whole document, every page with text is skipped. For one page:
   - without text: it is recognised;
   - with only invisible text, by Doxa or another program: Doxa asks before replacing it;
   - with visible text: Doxa says the page already has text, and changes nothing.
   Invisible text that cannot be removed safely, such as text inside a form XObject, is left alone and counts as text.
6. **Marks and removal.** Each word Doxa writes carries a `DoxaOCR` content mark. "⋮ › Remove recognised text" takes out the marked objects of
   the whole document, after a confirmation, and nothing else. It is shown only when there are some.
7. **No undo step.** Recognising and removing text are not in the undo history. A page removal is undone from a copy of the document
   (ADR-0026) that may be older than some recognised text, so the engine carries that text over to the restored document, page by page.
   A test covers it.
8. **Font.** The text uses the Noto Serif that the app already bundles (OFL-1.1). The engine reuses the font of the words already in the
   document, so a file holds it once. A character the font lacks must not lose the rest of its word.

## Consequences

- Long jobs lose at most one batch, and the text is searchable while the rest is being recognised.
- More saves per job: 25 for a book of 500 pages. Each one rewrites the file, so the cost on the tablet with a book of 100 MB must be
  measured, and the batch size adjusted if it disturbs reading.
- Search results, extracted text and thumbnails must be refreshed for the pages of each batch.
- Text recognised by Doxa and changed by another program may lose its marks. Then Doxa treats it as another program's invisible text.
- The build of the Tesseract AAR from its tagged source (R20) is still needed before a release with OCR.

## Alternatives considered

- **All or nothing, as in ADR-0007:** simpler, but loses many minutes of work on a book.
- **Saving after each page:** loses nothing, but rewrites a large file hundreds of times.
- **An undo step for the job:** fits the other edits, but undoing pen strokes would first take away the text, with nothing to see.
- **Recognising the marks by font or render mode instead of a mark:** other OCR programs write invisible text as well.
- **A tiny font without glyphs, as Tesseract's own PDF output uses:** smaller, but PDFium takes the characters from the font's own table, so
  the text could not be read back as it was written. Not tried.
