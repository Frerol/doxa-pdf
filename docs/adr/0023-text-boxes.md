# ADR-0023 — Text boxes as FreeText with outlined letters

- **Status:** Accepted (maintainer decision 2026-12-27)
- **Date:** 2026-12-27

## Context

FR-NOTE-003 and FR-NOTE-007 (alpha 3, #194) add text boxes with a choice of fonts: three bundled ones and the system's. A box has to look the
same in every reader, also where its font is missing, and stay editable in Doxa.

The PDF annotation for this is `FreeText`. PDFium limits how its appearance can be written, as [ADR-0016](0016-area-highlight-appearance.md)
found for highlights: `FPDFAnnot_AppendObject` takes only Ink and Stamp annotations (checked again: it refuses FreeText), and a stream set with
`FPDFAnnot_SetAP` gets no font resources, so it cannot show text with a font.

A throwaway test on Doxa's PDFium wrote each letter as a filled path instead, from `FPDFFont_GetGlyphPath`, in whole font units placed by a
matrix. Equal letters are then equal bytes, which PDFium's full save compresses well. The size of one box's appearance in the file:

| Font | 100 characters | 240 characters | 1200 characters |
|---|---|---|---|
| Manrope | 5.4 KB | 7.6 KB | 27 KB |
| Noto Serif | 7.4 KB | 11 KB | 46 KB |
| JetBrains Mono | 4.6 KB | 6.5 KB | 24 KB |

Poppler drew all of them correctly. The same test showed that PDFium uses the default weight of a variable font: Manrope came out in
ExtraLight.

## Decision

1. **A `FreeText` annotation** with the text in `/Contents`, and the size, the colour and a standard font of the same kind in `/DA`, so other
   readers list it and can edit it. The background is part of the appearance.
2. **The appearance holds the letters as outlines**, written with `FPDFAnnot_SetAP` after every other setter. No font goes into the PDF.
3. **Private keys** keep what `/DA` cannot say: the font's name, the background and the box's width as chosen. A box edited in another app, whose
   `/Contents` no longer matches, is laid out again when it is next edited in Doxa.
4. **One layout for screen and file.** `doxa_core` reads the font's metrics and breaks the lines; Flutter paints and the engine writes the
   same lines, without kerning or ligatures.
5. **Bundled fonts**, all under the SIL OFL 1.1 and each checked before it enters: Manrope, Noto Serif and JetBrains Mono, as static Regular
   files.
6. **Missing fonts.** A letter the chosen font lacks is taken from Noto Serif or a system font; one that no font has shows the font's empty box. A
   box whose font is not on this device still looks right, as its outlines are in the file; editing it uses the bundled font of the same kind
   and says so.

## Consequences

- A box looks the same in every reader and on paper, with any font, and the file never carries a font (no size of hundreds of KB, no
  question about a system font's embedding permission).
- The letters cannot be selected as text on the page in other readers. The text stays readable to them in `/Contents`, and Doxa's search and
  export use that.
- A reader that rebuilds the appearance, as after an edit in another app, shows its own font.
- Scripts that need shaping (Arabic, Devanagari) or right-to-left order are not laid out correctly. They need a shaping library and
  a later decision.
- The app grows by about 1.1 MB for the fonts, before compression.

## Alternatives considered

- **A Stamp with real text** and an embedded font. PDFium can write it, but other readers treat it as a picture, and it puts the whole
  font in the file (60 KB to 350 KB in the test), again after an edit.
- **FreeText without an appearance.** Readers build their own with their own font, and some show nothing.
- **Real text written by our own code after the save**, as [ADR-0018](0018-writing-the-outline.md) does for the outline, with a font subset.
  The best PDF, but it needs a font subsetter and a second writer for a small gain. It stays possible later: `/Contents` and the private
  keys hold all it needs.
