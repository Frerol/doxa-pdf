# 11 — MVP Definition

Agreed with the maintainer on 2026-11-24 (offline dictionary and the feature review below added the same day). The MVP is **Android-only** and is shipped as a series of **public
pre-releases on GitHub** (no stores yet): five **alphas**, each usable on its own; then **betas** and **release candidates** until the MVP becomes
**Doxa PDF 1.0.0** (release stages and version numbers: [07 — Build & Release §4](07-build-release.md#4-versioning--release-process), decided 2026-11-26).

Earlier documents, including the accepted ADRs and the spike reports, call the alphas **v0.1–v0.4**: v0.1 is `1.0.0-alpha.1`, v0.2 is `alpha.2`, v0.3 is `alpha.3`
and v0.4 is `alpha.4`.

## 1. Target

| Item | Decision |
|---|---|
| Platform | Android tablet first, phones supported. Desktop comes after the MVP: **Linux first**, then Windows |
| Reference device | **Samsung Galaxy Tab S10 FE with S Pen, Android 16** ([QA §4](06-quality-assurance.md#4-performance-budgets)) |
| Minimum Android | **Android 10 (API 29)** |
| Typical documents | **Large textbooks** (hundreds of pages, 50 MB+), **scientific articles** (two columns, formulas), **scanned material** (frequent) |
| Distribution | Signed APKs on GitHub Releases (also installable through Obtainium) |
| UI languages | **Portuguese (pt-BR) and English** from the first alpha; Spanish, French and German from alpha 5 |
| Interop targets | Acrobat Reader, a widely used commercial Android reader, Firefox (pdf.js), Chrome, Okular. Checks with pdf.js, Poppler and MuPDF are to be automated in CI ([QA §1](06-quality-assurance.md#1-test-pyramid)); manual checks on Acrobat and that Android reader before each pre-release |

## 2. Interaction model

- **The S Pen always writes** with the current pen (or erases with the eraser end/side button). No mode switch is needed.
- **Fingers read**: scroll, zoom, tap and select text, and never annotate with a drag (changed 2026-11-28, [UX §7](05-ux-design.md)); a finger tap places a note or a stamp.
- **The toolbar starts at the top**, below the app bar, and stays visible while annotating; on tablets it can be docked to any edge.
- Devices without a stylus cannot draw yet: drawing with a finger there is [#268](https://github.com/Frerol/doxa-pdf/issues/268), in alpha 5.

## 3. Alphas and scope

### Alpha 1 (`1.0.0-alpha.1`) — Reader
| Area | Included |
|---|---|
| Files | System picker, "Open with" intents, recents (thumbnail + progress), **library folders**, **favorites**, rename/move/delete, **tabs** for several open documents, password-protected PDFs |
| Reading | All four layouts: **continuous vertical, single page, two pages side by side, horizontal**. Zoom, fit width/page, fullscreen. Remember page and zoom per document. Save layout, cover page, tap zones and keep zoom as global defaults. **Right-to-left** page order is per document |
| Navigation | **Outline**, **thumbnails**, go to page, links + back/forward |
| Search & text | **Full-text search** (diacritic-insensitive), text selection + copy, **offline dictionary** for the selected word or short phrase (StarDict dictionaries imported by the user, [ADR-0009](../adr/0009-offline-dictionary.md)) |
| Comfort | Global **night, sepia and custom colour** modes, light/dark theme, pt-BR + en |

### Alpha 2 (`1.0.0-alpha.2`) — Study core: markup + pen ★ (the point where the maintainer starts studying with Doxa daily)
| Area | Included |
|---|---|
| Text markup | **Highlight, underline, strikeout, squiggly**, color palette, sticky tool, edit/recolor/delete, correct selection order in two-column articles, **smart highlighter** that snaps a stroke over text to its words (the smart pen is out until a clearer design is found, #188) |
| Scanned pages | **Area highlight** (rectangle) and the highlighter pen, until OCR arrives in alpha 4 |
| Pen | **Pressure-sensitive** pen, **highlighter pen**, **style presets for every tool**, free colour picker, S Pen side button and eraser mapping |
| Eraser | **Whole-stroke and partial** erasers |
| Selection | **Lasso**: move, resize, recolor, delete |
| Safety | Undo/redo, **autosave into the original file** with atomic write + crash-recovery journal |

### Alpha 3 (`1.0.0-alpha.3`) — Notes & review
| Area | Included |
|---|---|
| Notes | **Notes attached to highlights**, **sticky notes**, **text boxes** (with font choice), **blank/ruled/grid/dotted note pages** inserted between pages |
| Drawing extras | **Shapes** (line, arrow, rectangle, ellipse, and since 2026-12-27 triangle, other polygons, cloud, polyline and arrow tips), **shape recognition** (hold at the end of a stroke), **stamps** (✓ ✗ ? ! and custom text) |
| Review | **Annotations panel** (filter by color/type/author, jump to item, recolour, lock or delete several), **color labels** ("Definition", "Exam"…), **bookmarks**, **outline editing**, **search results list**, **lock** and **hide** annotations, **Markdown export** of highlights and notes |
| Output | **Print** (with or without annotations), optional **backup of the original**, warning when the file changed outside Doxa |

### Alpha 4 (`1.0.0-alpha.4`) — OCR + first page tools
| Area | Included |
|---|---|
| OCR | On-device **Tesseract** OCR (pt + en models) adds an invisible text layer to scanned pages. Runs per page or for the whole document in the background and can be cancelled. Afterwards those pages support search, selection and text markup |
| Pages | **Remove** and **rotate** pages from the thumbnail grid, with undo |

### Alpha 5 (`1.0.0-alpha.5`) — without a stylus, more page tools → feature complete
Split from alpha 4 so that what is ready and the fixes reach users sooner (maintainer decision 2026-12-28).

| Area | Included |
|---|---|
| Without a stylus | Annotating with a finger on phones and tablets that have no pen, and layouts that fit phones ([#268](https://github.com/Frerol/doxa-pdf/issues/268)) |
| Pages | **Reorder** and **duplicate** pages in the thumbnail grid |
| OCR | More languages, downloaded when the user asks ([#415](https://github.com/Frerol/doxa-pdf/issues/415)) |
| Interface languages | Spanish, French and German, besides English and Brazilian Portuguese. Other languages are left to the community ([#437](https://github.com/Frerol/doxa-pdf/issues/437), maintainer decision 2026-12-29) |

### Betas, release candidates and 1.0.0
Alpha 5 completes the MVP's features. From then on no new features enter 1.0.0:
- **Betas** (`1.0.0-beta.1`, `beta.2`…): testing and fixes. Performance pass on large textbooks, fixes from alpha and beta feedback, interop sweep.
- **Release candidates** (`1.0.0-rc.1`, `rc.2`…): no known S1 bugs; only fixes for problems found in the candidate.
- **1.0.0**: the first stable release, once the [exit criteria](#5-mvp-exit-criteria) are met.

## 4. Explicitly not in the MVP
Desktop builds (Linux comes in 1.1.0), store publishing, annotation sync between devices,
forms/signatures, Acrobat-style editing, EPUB, OPDS, KoSync and cloud storage accounts, and the other items marked *later* in
[requirements](02-requirements.md) (reflow, read-aloud, in-app translation, measurement, redaction, scanning…).
The rest of page organization also comes after 1.0.0: inserting an image or another PDF, extracting, merging, splitting, cropping and editing
page labels (FR-UTIL-012, maintainer decision 2026-12-28).

## 5. MVP exit criteria
These decide when a release candidate becomes 1.0.0.
1. The maintainer studies a full textbook chapter and a scientific article on the reference tablet using only Doxa PDF: highlighting, handwriting, notes, review and export.
2. Ink latency and scrolling meet [NFR-PERF-003/004](02-requirements.md#21-performance-perf) on the reference tablet.
3. A 1000-page, 100 MB+ textbook opens, scrolls and searches within budget.
4. A scanned chapter can be OCR'd, then searched and highlighted.
5. Annotations display correctly in every interop target listed in §1.
6. No known S1 bugs. Zero annotation loss in kill/crash tests.
