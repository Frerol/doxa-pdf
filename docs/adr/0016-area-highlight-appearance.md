# ADR-0016 — Area highlights carry their own appearance

- **Status:** Accepted (maintainer decision 2026-11-29)
- **Date:** 2026-11-29

## Context

FR-MARK-009 adds an area highlight: the text highlighter's Rectangle mode draws a rectangle over a figure or a scanned page
(`05-ux-design.md` §7, #202). It is a `Highlight` with one quad, so other readers list and edit it as a highlight.

[ADR-0008](0008-annotation-save-strategy.md) writes text markup without `/AP`: every reader we checked builds a good appearance from
`/QuadPoints`, `/C` and `/CA`, with Multiply. For a rectangle that is not enough. Poppler (Okular) and MuPDF round the ends of a
Highlight quad in proportion to its height, so a tall rectangle becomes a pill; Acrobat Reader draws a rectangle (checked on the reference
tablet on 2026-11-29, risk R4).

PDFium cannot build an appearance from page objects for a Highlight: `FPDFAnnot_AppendObject` takes only Ink and Stamp annotations.
`FPDFAnnot_SetAP` takes a content stream. When the annotation has `/CA`, PDFium gives that stream an ExtGState `/GS` with the opacity
and the Normal blend mode, and no other resources. Spike C saw no resources because its test annotation had no `/CA`. Readers do not apply
the annotation's `/CA` to an appearance themselves, so the stream has to set `/GS`.

## Decision

An area highlight is a `Highlight` with one quad and the private key `/DoxaArea`, so Doxa can tell it from a text highlight. After
every other setter, Doxa writes its normal appearance with `FPDFAnnot_SetAP`: `/GS gs`, the colour, and the quad filled with square
corners. Changing it rebuilds it, like any Doxa annotation. Text markup stays without `/AP`, as ADR-0008 says.

Doxa draws an area highlight on screen with square corners and, like other highlights, with Multiply. Its markup menu offers no other
markup kind, because there are no words to underline.

## Consequences

- An area highlight looks the same in Acrobat, Poppler and MuPDF: a translucent rectangle with square corners. This was checked with
  Poppler and MuPDF on normal and rotated pages.
- In other readers it uses the Normal blend mode, not Multiply. With the preset's opacity, the text and the figure under it stay
  readable but slightly washed out, and dark lines are a little lighter than with Multiply.
- A reader that rebuilds appearances (an edit in another app) may replace ours with its own pill. That is the same as any annotation
  another app edits.
- If PDFium later lets `FPDFAnnot_AppendObject` take a Highlight, or a Dart writer of our own comes (ADR-0008, post-MVP), the
  appearance can multiply. Then `/DoxaArea` still tells which highlights to rebuild.

## Alternatives considered

- **A Highlight without `/AP`**, like other text markup. It is the simplest and it multiplies, but it is a pill in Okular and MuPDF.
- **A Stamp with an appearance from page objects.** It would have square corners and Multiply everywhere, but other readers treat a
  stamp as a movable picture, not a highlight, and Doxa would need another annotation type.
- **A Square annotation.** Other readers treat it as a shape with a border. It needs its own appearance for Multiply, which has the same
  PDFium limit as a Highlight.
- **Several thin quads stacked into the rectangle.** Each quad gets small rounded ends, so the sides look scalloped.
