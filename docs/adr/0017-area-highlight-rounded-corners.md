# ADR-0017 — Area highlights have slightly rounded corners

- **Status:** Accepted (maintainer decision 2026-11-29)
- **Date:** 2026-11-29
- **Supersedes:** the square corners of [ADR-0016](0016-area-highlight-appearance.md); the rest of ADR-0016 stands.

## Context

[ADR-0016](0016-area-highlight-appearance.md) gave area highlights (FR-MARK-009) their own appearance with square corners. Without an
appearance, readers draw a Highlight with ends rounded in proportion to the quad's height, and a tall rectangle becomes a pill.

The maintainer checked the Rectangle mode on the reference tablet (2026-11-29, #202). It works well, but they would prefer slightly rounded
corners (#218). Text highlights in Doxa already have rounded corners, a fifth of the line height.

## Decision

An area highlight has corners of a fixed radius, `TextMarkup.areaCornerRadius` (2.5 pt), never more than half its shorter side. That is
about what a text highlight has on an ordinary line, so both kinds of highlight look alike.

The appearance stream that ADR-0016 writes fills the quad with those corners, each a cubic Bézier close to a quarter circle. Doxa draws
the same shape on screen. Because the radius is fixed and drawn by Doxa, a tall area highlight keeps straight sides in every reader. It
does not become a pill.

## Consequences

- An area highlight looks the same in Doxa, Acrobat, Poppler and MuPDF: a translucent rectangle with small rounded corners.
- Area highlights saved before this change keep their square corners in other readers until they are edited, which rebuilds their
  appearance. Doxa draws them with the new corners at once. Only builds between #208 and this change wrote square corners.

## Alternatives considered

- **Square corners** (ADR-0016). They are simple, but the maintainer found them harsher than the rest of the highlights.
- **A radius by height, as for text highlights.** A tall rectangle would become a pill again, in Doxa as in other readers.
