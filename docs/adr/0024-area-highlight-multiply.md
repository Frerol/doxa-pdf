# ADR-0024 — Area highlights multiply with the page

- **Status:** Accepted (maintainer decision 2026-12-28)
- **Date:** 2026-12-28
- **Supersedes:** the Normal blend mode of [ADR-0016](0016-area-highlight-appearance.md); the rest of ADR-0016 and
  [ADR-0017](0017-area-highlight-rounded-corners.md) stands.

## Context

ADR-0016 gave area highlights an appearance written with `FPDFAnnot_SetAP`. PDFium gives it the Normal blend mode, and ADR-0016 accepted a
slightly washed-out text, counting on the preset's opacity. The presets' opacity is 100 %, though, so in a reader that draws our appearance
as written the highlight **covers the text**. The interop file made for alpha 3 showed it with Ghostscript. At 100 % PDFium also leaves out
the `/GS` graphics state that our stream names, which Poppler reports as an error.

ADR-0016 foresaw that a writer of our own could multiply. That writer now exists: the step after PDFium's full save
([ADR-0018](0018-writing-the-outline.md)).

## Decision

1. When an area highlight was written since the last save, the step after the full save gives its appearance the `/GS` it names, with
   `/BM /Multiply` and the annotation's opacity. It rewrites only that stream's dictionary and copies its data as it is. PDFium's second full
   save folds the change, as for the outline.
2. Only the pages changed since the last save are read. An area highlight laid out in another way is left alone, and never makes a save fail.
3. In an **encrypted** file, which that step cannot change, an area highlight has no appearance: some readers round its ends by its height, but
   the text stays readable.

## Consequences

- The text under an area highlight is readable at any opacity, as in Doxa.
- A save after adding or changing an area highlight costs one more write to memory and one more load, as an outline change does.
- Area highlights saved by an earlier alpha keep their old appearance until they, or a Doxa annotation before them on the page, change.

## Alternatives considered

- **A lower default opacity:** the text would still be washed out, and 100 % would still hide it.
- **No appearance at all:** tall highlights are pills in Okular and MuPDF, which ADR-0016 rejected.
