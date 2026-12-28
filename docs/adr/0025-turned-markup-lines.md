# ADR-0025 — Markup lines on turned text carry their own appearance

- **Status:** Accepted (maintainer decision 2026-12-28)
- **Date:** 2026-12-28
- **Supersedes:** point 2 of [ADR-0008](0008-annotation-save-strategy.md) (no `/AP` for text markup), only for the lines described here

## Context

ADR-0008 writes text markup without an appearance, because every reader tested in Spike C drew it well. The alpha 3 interop file showed
otherwise for underlines, strikeouts and squigglies on a page with `/Rotate 90` (#400): Firefox and Chrome draw a short vertical line,
Ghostscript draws the line on the wrong side, and Okular does not show the squiggly. Those readers draw the line along the bounding box of
the quad in page space, without its direction. Highlights fill the quad and are right everywhere.

## Decision

1. An underline, a strikeout or a squiggly with a line that does not run left to right in PDF user space (by more than one degree) is written
   **with** an appearance: the outlines Doxa draws on screen, filled in its colour and opacity.
2. All other text markup stays without `/AP`, as ADR-0008 says.
3. `doxa_core` computes the outlines once (`markupLineOutlines`), for the screen and for the PDF.

## Consequences

- These lines look the same in every reader that draws appearances, with Doxa's line style and thickness.
- A reader that edits one of them may replace our appearance with its own.
- Lines saved by an earlier alpha get their appearance when they, or a Doxa annotation before them on the page, change.

## Alternatives considered

- **An appearance for every text markup:** the same look everywhere, but it changes files that already work, and highlights would need the
  extra save step of [ADR-0024](0024-area-highlight-multiply.md).
- **Another order of the quad's points:** readers differ in how they read `/QuadPoints`; the bounding box they use stays the same.
