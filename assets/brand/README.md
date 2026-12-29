# Doxa PDF brand assets

The identity is a book with Greek letters from GFS Neohellenic (see below). The
earlier one used the italic lowercase delta (δ, for δόξα) from EB Garamond. Hard cuts separate magenta at the hook tip, green to the bowl
junction, purple down the right and along the base, and orange on the return.
A fuller branding will come later ([UX §5](../../docs/plan/05-ux-design.md#5-visual-design)).

| File | Use |
|---|---|
| `doxa-icon.svg` | App icon on the dark background |
| `doxa-icon-light.svg` | App icon on a light background |
| `doxa-glyph.svg` | Earlier glyph, no longer shipped |
| `doxa-book.svg` | The book with the whole word δοξα, for 64 px and up: README, docs and the PNGs below |
| `doxa-android-foreground.svg` | Android app icon: the book with the delta, on Doxa purple |
| `doxa-delta.svg` | The delta of the book alone, inside the app |
| `doxa-android-splash.svg` | The same delta on the splash, in the lighter colours |
| `doxa-android-mono.svg` | Android 13+ themed icon: only the delta |
| `doxa-adaptive-foreground.svg` | Earlier Android foreground, no longer shipped |
| `doxa-glyph-mono.svg` | Earlier single colour glyph, no longer shipped |
| `banner.png` | README header (1280×320) |
| `social-preview.png` | GitHub social preview (1280×640) |

| Colour | Hex |
|---|---|
| Magenta | `#D6336C` |
| Green | `#2BAE66` |
| Purple | `#7048E8` |
| Orange | `#F08C00` |
| Ink (background) | `#161A23` |
| Paper (light background) | `#F5F6FA` |

The Android app icon (maintainer decision 2026-12-28) is a closed book, with the
delta in the same colour order. On the dark cover the colours are lighter:
`#DF618D`, `#2FBF71`, `#9F84F0` and `#FFA425`. The book was designed by the maintainer.
`doxa-book.svg` has the same cover with one colour per letter; the letters touch on purpose.

Keep the colour order (magenta → green → purple → orange) and the hard cuts. Do not add gradients, outlines or effects.
The wordmark in the PNGs is set in Noto Sans (SIL Open Font License 1.1).

## Font

- EB Garamond Italic variable font (`EBGaramond-Italic[wght].ttf`), name-table
  version `Version 1.003`, instance `wght=600`, glyph `U+03B4`.
- [Google Fonts repository source](https://github.com/google/fonts/blob/f8c1d3d6cc75e30d77130bdcbfbff27e3b6233fe/ofl/ebgaramond/EBGaramond-Italic%5Bwght%5D.ttf),
  commit `f8c1d3d6cc75e30d77130bdcbfbff27e3b6233fe`.
- SHA-256 `bba2c4499c93c9612b90b9825d32b07da52fce2fe57562a1eb6b833553f93c4e`.
- SIL Open Font License 1.1.
- `Copyright 2017 The EB Garamond Project Authors (https://github.com/octaviopardo/EBGaramond12)`

The font file is not distributed. To regenerate the five brand SVGs, run
`python3 tools/generate_brand_glyph.py --font <path>` from the repository
root with fontTools installed. The generator verifies the font hash, extracts
and normalises the delta, and applies the colour cuts.

The letters of the book come from another font: GFS Neohellenic Regular,
version 1.0, glyphs `U+03B4`, `U+03BF`, `U+03BE` and `U+03B1`, drawn in the perspective of the book.
SIL Open Font License 1.1, `Copyright (c) 2007, Greek Font Society
(www.greekfontsociety.org | gfs@greekfontsociety.org), with Reserved Font Name
'GFS Neohellenic'`. The book and delta SVGs are edited by hand, not by the generator.

## Generated app assets

Run `tools/generate_android_icons.sh` from the repository root with `rsvg-convert`
from the librsvg command-line tools installed. All generated PNGs come from the
original Doxa SVGs in this directory and are GPL-3.0-or-later.

- [Android resources](../../app/android/app/src/main/res/) use
  `mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}` for the launcher PNGs. The
  adaptive foreground uses `doxa-android-foreground.svg` and the monochrome
  layer `doxa-android-mono.svg`, at 108, 162, 216, 324 and 432 px, over the
  purple colour resource. The book stays inside the circle that every launcher
  shows. Legacy icons, at 48, 72, 96, 144 and 192 px, show the same on a tile.
- `doxa-android-splash.svg` is rendered to `drawable-*/doxa_splash.png`
  at 288, 432, 576, 864 and 1152 px. At 288 dp, the artwork fits inside the
  192 dp circle for an [Android splash icon without an icon background](https://developer.android.com/develop/ui/views/launch/splash-screen#dimensions).
  The system splash and the launch window both use Ink in light and dark modes.
- [Flutter assets](../../app/assets/brand/) use `doxa-delta.svg` at 96, 192
  and 288 px for the home screen's 96 logical pixel glyph.
