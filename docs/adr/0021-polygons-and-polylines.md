# ADR-0021 — Polygons, clouds and polylines as ink

- **Status:** Accepted (maintainer decision 2026-12-27)
- **Date:** 2026-12-27

## Context

The maintainer asked for more shapes (FR-NOTE-013, #361): diamond, trapezium, pentagon, hexagon, heptagon, octagon, cloud and polyline.
PDF has `/Polygon` and `/PolyLine` for them, but PDFium creates neither and cannot write their `/Vertices`, the limit
[ADR-0020](0020-lines-arrows-and-stamps.md) met with `/Line`.

## Decision

1. **They are Ink annotations**, as lines and arrows are, marked by the private key `DoxaShape` with two new values: `polygon` (one closed
   stroke) and `polyline` (one open stroke). Their points are the shape's corners; there is no pressure.
2. **The file does not say which polygon it is.** A hexagon and a trapezium differ only in their points. A cloud is a polygon whose points
   follow its curves closely enough to look smooth.
3. **A polygon can have a fill**, kept in a private key and drawn in Doxa's own appearance, under the outline.
4. Other apps' polygons and polylines stay `OtherAnnotation`, untouched.

## Consequences

- No change to PDFium and no full PDF writer.
- Moving, resizing and turning act on the points, so these shapes **turn freely**, unlike `/Square` and `/Circle`. A rectangle recognised at
  a slant (FR-INK-010), which stays ink today, could later become a polygon.
- Another reader lists them as ink, not as "Polygon". One that rebuilds ink from `/InkList` shows the outline without the fill.
- An older Doxa version reads an unknown `DoxaShape` as plain ink, and drops the fill if it edits the shape.
- A cloud's bumps grow with it when it is resized.

## Alternatives considered

- **`/Polygon` and `/PolyLine` written after the save**, like ADR-0018's outline: the right subtypes, but every edit would need that step.
- **`/Square` with its own appearance:** gives a fill, but a reader that rebuilds the appearance would show a rectangle.
