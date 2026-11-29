# ADR-0015 — A fresh editing instance before saving removed annotations

- **Status:** Accepted (maintainer decision 2026-11-28)
- **Date:** 2026-11-28

## Context

[ADR-0008](0008-annotation-save-strategy.md) saves the editing instance with a full `FPDF_SaveAsCopy` to a temporary file, verifies it
and replaces the document. Doxa updates its own annotations by removing them and creating them again, and the pen joins each new stroke
to the previous Ink annotation that way (FR-INK-011).

On the reference tablet a few handwritten words grew a 154 KB file to 533 KB. PDFium's `FPDFPage_RemoveAnnot` takes an annotation off the
page's `/Annots`, but `FPDF_SaveAsCopy` still writes every object created in that instance, used or not: each join left a full copy of
the previous annotation and its appearance in the file. Objects that were already unused when a file was loaded are not written again.

Updating an Ink annotation in place does not help: PDFium regenerates an existing appearance stream without changing its `/BBox`, so new
strokes outside the first stroke's box are drawn distorted, and the API cannot change the `/BBox`.

## Decision

The engine marks the editing instance when an annotation is updated or deleted in it (anything but an addition). Before saving a marked
instance, it writes the instance to memory with the same full save, loads that copy as the new editing instance, and saves from it as
ADR-0008 describes (temporary file, verification, atomic replace). The copy holds the removed objects only as unused objects of the file
it came from, so the saved file has none. If the copy cannot be made, the old instance is saved as before.

## Consequences

- Saved files hold no unused annotation objects, whatever edits came before: pen joins, style changes, deletions, later the eraser.
- A save after an update or a deletion costs one more full write to memory and one load, on the engine isolate. For a large book this can
  add a second or two to a background save, and memory briefly holds about two copies of the file.
- The editing instance is replaced on such saves; nothing outside the backend holds it.

## Alternatives considered

- **Updating Ink annotations in place.** No new objects, but PDFium keeps the appearance's first `/BBox`, which distorts later strokes.
- **Reloading the editing instance after each save only.** Cheap, but each saved file keeps the unused objects of the edits made since the
  previous save.
- **An incremental save.** Ruled out by ADR-0008.
