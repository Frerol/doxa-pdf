# ADR-0020 — Lines and arrows as ink, stamps with their own appearance

- **Status:** Accepted (maintainer decision 2026-12-10)
- **Date:** 2026-11-30

## Context

Alpha 3 adds shapes (FR-NOTE-004: line, arrow, rectangle, ellipse; #234) and stamps (FR-NOTE-006: ✓, ✗, ?, !, "Important", "Review"
and custom text; #236). Doxa writes annotations with PDFium and gives its own ones their appearance ([ADR-0005](0005-rendering-pipeline-and-foreign-annotations.md),
[ADR-0008](0008-annotation-save-strategy.md)).

PDFium creates `/Square`, `/Circle`, `/Stamp`, `/Text` and `/Ink` annotations, but **not** `/Line` (`FPDFAnnot_IsSupportedSubtype`), and it
cannot write the arrays a line needs (`/L`, `/LE`). Rectangles and ellipses are `/Square` and `/Circle` (done in the note and shape base
of #232 and #234). An appearance stream set with `FPDFAnnot_SetAP` gets no font resources, so text cannot be drawn there; page objects
appended with `FPDFAnnot_AppendObject` (as Doxa's ink does) can carry text with a font PDFium embeds.

## Decision

1. **Lines and arrows are Ink annotations** with one two-point stroke, marked with a private key `DoxaShape` (`line` or `arrow`). Their
   appearance is Doxa's own: the line, and for an arrow a filled head at the end, drawn as page objects. Readers that ignore the key show
   the appearance, so the arrow head shows everywhere; readers that rebuild ink from `/InkList` show the line without the head.
2. **Stamps are `/Stamp` annotations** with Doxa's own appearance:
   - the symbols (✓, ✗, ?, !) as vector paths, so no font is needed;
   - text stamps ("Important", "Review" and custom ones) as a rounded frame and a text object in a standard font (Helvetica-Bold, which
     covers Portuguese and the other Latin languages), appended with `FPDFAnnot_AppendObject`; text outside that font's range falls back
     to a bundled free font loaded with `FPDFText_LoadFont`;
   - `/Name` is not written (PDFium writes only strings); a private key `DoxaStamp` keeps the symbol or the text.
3. Other apps' lines, arrows and stamps stay `OtherAnnotation`, untouched.

## Consequences

- Shapes and stamps need no change to PDFium and no full PDF writer.
- Another reader lists Doxa's arrows as ink ("Pen", "Freehand"), not as "Line"; moving one there moves the stroke, and the arrow head
  follows only where the reader keeps the appearance.
- Text stamps in a standard font are not embedded; readers substitute Helvetica, which every reader has. A bundled fallback font adds its
  size to the file only when used.

## Alternatives considered

- **`/Line` written after the save** (like ADR-0018's outline writer): the right subtype, but every line edit would need that post-step,
  and moving or recolouring a line could no longer go through PDFium.
- **Polygon or PolyLine:** not creatable in PDFium either.
- **Stamps as images:** simple to draw, but blurry when zoomed and larger in the file.
