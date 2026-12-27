# ADR-0022 — Arrow tips

- **Status:** Accepted (maintainer decision 2026-12-27)
- **Date:** 2026-12-27

## Context

The maintainer asked for arrows with different tips, also on both ends (FR-NOTE-014, #373). PDF gives a `/Line` two line endings (`/LE`), but
Doxa's arrows are Ink annotations, because PDFium cannot create `/Line` ([ADR-0020](0020-lines-arrows-and-stamps.md)).

## Decision

1. An arrow has one of four tips: **filled triangle**, **open** (two barbs), **circle** or **bar**. It is on the arrow's end, or on both ends.
2. Two private keys keep them, beside `DoxaShape` = `arrow`: `DoxaArrowTip` with the tip's name, and `DoxaArrowEnds` = `both`. Neither is
   written for a filled triangle on one end, so today's arrows do not change.
3. `/InkList` stays the arrow's two ends. The tips are drawn in Doxa's own appearance and worked out again from the width and the keys.

## Consequences

- Other apps show the right tips from the appearance. One that rebuilds ink from `/InkList` shows a plain line, as with arrows today.
- An older Doxa version reads these arrows with one filled triangle, and draws that if it edits the arrow.
- The four tips are `ClosedArrow`, `OpenArrow`, `Circle` and `Butt` of `/LE`, so a later move to `/Line` would lose nothing.

## Alternatives considered

- **A different tip on each end:** more choices than studying needs; a key for the start could be added later.
- **One name for each combination** in `DoxaShape`: older versions would read the arrow as plain ink.
