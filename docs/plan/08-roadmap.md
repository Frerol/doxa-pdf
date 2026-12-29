# 08 — Roadmap

Milestones are defined by **scope and exit criteria**, not dates. Each milestone ends with a tagged release that users can install.
The MVP (M1–M4) is **Android-only** and detailed in [11 — MVP Definition](11-mvp.md): M1–M4 end with the alphas `1.0.0-alpha.1`–`alpha.5`,
and M4 continues through betas and release candidates to **1.0.0**. After 1.0.0, each milestone is a minor release
([07 — Build & Release §4](07-build-release.md#4-versioning--release-process)). Earlier documents call the alphas v0.1–v0.4.

```mermaid
flowchart LR
  M0[M0<br/>Foundations<br/>& spikes] --> M1[M1 · alpha 1<br/>Reader] --> M2[M2 · alpha 2<br/>Markup + pen ★] --> M3[M3 · alpha 3<br/>Notes & review] --> M4[M4 · alphas 4 and 5 → 1.0.0<br/>OCR, betas, RC<br/>MVP complete]
  M4 --> M5[M5 · 1.1.0<br/>Linux] --> M6[M6 · 1.2.0<br/>Windows] --> M7[M7 · 1.3.0<br/>Stores & accessibility]
```

## M0 — Foundations & technical spikes (Android focus) ✓
Goal: prove the risky parts before building features. **Done:** every spike is GO ([reports](../README.md#spike-reports)); the outcomes are noted below.
- Repository, CI skeleton, lints, FVM pin, pub workspace, ADRs 0001–0004.
- `pdfium_ffi` bindings and binary fetching on Android (Linux too, as the CI/test host).
- **Spike A (rendering):** engine isolate + tiles + annotations-off rendering on a large textbook. Decide the foreign-annotation layer (→ ADR-0005). *Outcome:* two PDFium instances per file (render / edit).
- **Spike B (ink):** S Pen pressure/tilt/buttons in Flutter on the reference tablet, plus a latency measurement. Decide whether the native front-buffer path is needed (→ ADR-0006). *Outcome:* not needed, pure Flutter at 5–7 ms.
- **Spike C (write):** create a highlight and an ink annotation with our own appearance streams, save incrementally via SAF, verify in Acrobat, a commercial Android reader, pdf.js and Okular. *Outcome:* incremental save is unusable, so the MVP uses full saves and AP-less markup (→ ADR-0008). Acrobat was checked later, on 2026-11-29 (R4).
- **Spike D (OCR):** Tesseract on Android. Check speed per page on the reference tablet, model size, and writing an invisible text layer with PDFium (→ ADR-0007). *Outcome:* Tesseract4Android in a Kotlin worker, ≤ 2.6 s per page.

Exit: a spike report for each with go/no-go; ADRs recorded; [risks](09-risks.md) updated.

## M1 — Alpha 1: Reader (Android) ✓
FILE-001..007, 011 · VIEW-001..014, 016..019 · TEXT-001, 002, 004, 008..010, 012 · BOOK-002 · SET-001, 002.
Exit: open and read large textbooks and articles on the reference tablet within the performance budgets.

## M2 — Alpha 2: Study core, markup + pen ★ ✓
MARK-001..005, 008..010, 012, 013 · INK-001..009, 011, 012 · TEXT-005..007 · VIEW-023 · ANNO-001, 002, 006, 009 · SAVE-001..003, 005 · FILE-010 · SET-003.
Exit: a student can highlight and handwrite through a whole chapter with the S Pen, without data loss; annotations interoperate with all [interop targets](11-mvp.md#1-target).

## M3 — Alpha 3: Notes & review ✓
FILE-008 · TEXT-003 · MARK-006, 007, 011, 014 · INK-010 · NOTE-001..007, 013, 014 · ANNO-003..005, 008 · BOOK-001, 003 · SAVE-006, 007.
Exit: review panel, color labels, bookmarks, Markdown export, note pages and shapes complete the study workflow.
- The note tool, hidden from the tool row in alpha 2 because notes did not work yet (#209), is offered again (done in #302).
- NOTE-002 (a note on a markup) moved here from M2 with the other notes (maintainer decision 2026-11-29).
- NOTE-013 and 014 (more shapes, arrow tips) were added on 2026-12-27 at the maintainer's request.

## M4 — Alphas 4 and 5: OCR + pages, then betas and release candidates → 1.0.0
- **Alpha 4** ✓ (published 2026-12-29): UTIL-001 · NFR-PERF-009 · removing ([#397](https://github.com/Frerol/doxa-pdf/issues/397)) and rotating pages (UTIL-002).
- **Alpha 5** (split off on 2026-12-28, maintainer decision): use without a stylus ([#268](https://github.com/Frerol/doxa-pdf/issues/268)), reordering and duplicating pages (UTIL-002), more OCR languages ([#415](https://github.com/Frerol/doxa-pdf/issues/415)), the interface in Spanish, French and German (NFR-UX-006, [#437](https://github.com/Frerol/doxa-pdf/issues/437); moved here from M7 on 2026-12-29, maintainer decision).
- **Then** the betas (NOTE-012 page flaps, performance and interop sweep, feedback fixes) and release candidates.

Exit: the [MVP exit criteria](11-mvp.md#5-mvp-exit-criteria) are met and **1.0.0** is released.

## M5 — 1.1.0 Linux
Desktop layouts (expanded size class, side panels), keyboard shortcuts, FILE-009, XDG portals, tablet/pen input through GTK (desktop stylus spike first), Flatpak + AppImage on GitHub Releases.

## M6 — 1.2.0 Windows
Windows Ink/pen input, file associations, MSIX/Inno installer, code signing.

## M7 — 1.3.0 Stores & accessibility
SET-004, 005 · accessibility audit · store listings (Google Play, F-Droid, Flathub, winget) · [success criteria](01-vision-and-scope.md#7-success-criteria) met.
- **Other interface languages**, European Portuguese (pt-PT) among them, come from the community (maintainer decision 2026-12-29), on a translation
  platform such as Weblate. An ADR picks the platform first. The store listings are translated into the languages of the interface.

## Later candidates (order to be decided with the community)
1. Annotation sync via user-owned storage (FR-UTIL-006).
2. Reading extras: reflow, optional content layers, region capture, in-app translation (FR-VIEW-020..022, FR-TEXT-011).
3. More page organization, forms & signatures, images → PDF, camera scanning, new PDFs, redaction, compressed/protected copies (FR-UTIL-003..005, 008..012).
4. Study extras: read-aloud, reading ruler, flashcards from highlights, handwriting to text (FR-UTIL-007, FR-VIEW-015, FR-INK-014).
   Annotation extras: images, sound, attachments, links, measurement, bulk delete/flatten, PDF summary, customizable toolbar
   (FR-NOTE-008..011, FR-ANNO-007, 010, FR-SET-006). Library extras: type filter, widget (FR-FILE-012, 013).
5. Broader editing (content editing, encryption/compression via qpdf), each starting with an ADR.
6. iOS/macOS builds.
7. After all three platforms are complete: EPUB reading with highlights and comments (FR-LIB-001, 002), OPDS catalogs (FR-LIB-003),
   KoSync progress sync (FR-LIB-004) and cloud storage accounts (FR-LIB-005).
8. After EPUB, OPDS and KoSync are in: EPUB fixed-layout study mode with pen annotation (FR-LIB-006, [#174](https://github.com/Frerol/doxa-pdf/issues/174)).
