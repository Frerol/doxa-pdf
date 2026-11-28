# ADR-0014 — Tabler Icons, and the app's own glyphs for annotation tools

- **Status:** Accepted (maintainer decision 2026-11-28, #184). Supersedes [ADR-0011](0011-lucide-icons.md) and [ADR-0012](0012-filled-favourite-star.md).
- **Date:** 2026-11-28

## Context

In the tablet check of the annotation toolbar (#186, #187) the maintainer found that the tool icons do not say clearly enough what each
tool does. The best sign for underline, strikeout or squiggly is a letter with that line under or through it, drawn in the colour the
markup will have. Likewise for the pens: a pen with a stroke in the colour it will draw. In the dark theme, a tool tinted black was
invisible.

Lucide ([ADR-0011](0011-lucide-icons.md)) has about 1,600 outlined glyphs and no filled ones, so [ADR-0012](0012-filled-favourite-star.md)
draws a filled star by hand. The maintainer decided to move the whole app to another set, and chose Tabler Icons.

## Decision

### Icon set
Use [Tabler Icons](https://tabler.io/icons) (MIT) for every app-defined icon outside the annotation tools, at its default 2 px stroke.
Filled states (the favourite star, other on/off toggles) use Tabler's filled variants. ADR-0012's custom painter goes away.

### Bundled by us, not through a package
There is no official Flutter package, and the community ones depend on one maintainer each. Doxa bundles the upstream font itself:

- `tools/tabler_icons.lock` pins a Tabler release and the SHA-256 of its webfont archive.
- `tools/update_tabler_icons.py` (Python standard library only) downloads that archive, verifies it, copies the outline and filled TTF
  files and the licence into `app/assets/`, and generates `app/lib/src/icons/tabler_icons.g.dart`: one `IconData` constant per glyph,
  from the archive's codepoint map. The fonts and the generated file are committed, so a build needs no network. Generated files are
  not edited by hand.
- Flutter's icon tree-shaking keeps only the glyphs the app uses in the release APK.
- The MIT notice is bundled and registered on the licences page, as Lucide's was.

### The app's own glyphs for annotation tools
The tool row, the preset strip, the text selection menu and the markup menu draw the annotation tools with the app's own glyphs
(a `CustomPainter`), not with font icons:

- **Text markup:** a letter "A" with the markup in the current preset's colour: a band behind it (highlight), a line under it
  (underline), through it (strikeout) or a wave under it (squiggly).
- **Pens:** a Tabler pen or highlighter outline with a stroke under it in the preset's colour, as wide as the preset relative to its
  range.
- **Eraser, lasso, note:** Tabler glyphs, so the row keeps one style.
- **Contrast:** a coloured part whose contrast with the surface behind it is below 3:1 (WCAG non-text contrast) gets a thin outline in
  the surface's foreground colour, so black stays visible in the dark theme and pale yellow in the light one.
- The glyphs only ever show our own shapes and colours (`docs/process/clean-room.md` §4).

### Migration
One PR replaces every Lucide icon, removes `lucide_icons_flutter` and the Lucide notice, and adds the tool glyphs. The maintainer approves
the result on the tablet in both themes.

## Consequences

- About four times as many glyphs, including specific ones (dictionary, OCR, lasso) and filled variants, so selected states can change
  shape and not only colour.
- One fewer pub dependency, but Doxa owns updating the icon font: a lock entry and a script run, reviewed like `tools/pdfium.lock`.
- The repository carries the two upstream TTF files (a few MB); they change only when the lock does.
- Tool glyphs show the colour that will be used and stay visible in both themes. They must be kept in step with any new tool.
- `docs/process/clean-room.md` §4 and `05-ux-design.md` §8 now point here instead of ADR-0011.

## Alternatives considered

- **Keep Lucide.** The same outlined style, a smaller set and no filled glyphs; it does not fix what the maintainer saw.
- **A community Tabler package** (for example `tabler_icons_plus`). Less work now, but updates and licence metadata depend on a third
  party; the maintainer preferred bundling the font.
- **Phosphor Icons** (MIT, six weights including fill). A good set, but the maintainer chose Tabler.
- **Material Symbols** (Apache-2.0). Already left behind in ADR-0011 for unclear glyphs.
- **Tool icons from the font, tinted.** Simple, but a tinted glyph cannot show "this line, in this colour", and a dark tint disappears
  in the dark theme.
