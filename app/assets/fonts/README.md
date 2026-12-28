# Fonts

## Manrope

The interface font of Doxa PDF (docs/plan/05-ux-design.md §5).

- File: `Manrope-Variable.ttf`, the variable font with a weight axis (200–800).
- Designer: Mikhail Sharanda. Copyright 2018 The Manrope Project Authors (https://github.com/googlefonts/manrope).
- Source: the Google Fonts repository at commit `5026800714d07231937d92eb4cceabf06e05d74e`,
  [`ofl/manrope/Manrope[wght].ttf`](https://github.com/google/fonts/blob/5026800714d07231937d92eb4cceabf06e05d74e/ofl/manrope/Manrope%5Bwght%5D.ttf).
  SHA-256 `3ae11c49db0455a3cc33e37d380f20fdb8c7f8b41dc07625c177e3d87a9d6ae6`.
- Licence: SIL Open Font License 1.1, in `Manrope-OFL.txt` (same commit,
  SHA-256 `58172e0c0fac2cda8a37b348164bb55e44b0e69051e557e92b1d3f6910141f7b`). The app shows it on its licences page.

## Fonts of text boxes

ADR-0023, FR-NOTE-007. Static Regular files, all under the SIL Open Font License 1.1, with no reserved font name and no embedding restriction
(`fsType` 0). The app shows each licence on its licences page.

| File | Font and copyright | Source | SHA-256 |
|---|---|---|---|
| `Manrope-Regular.ttf` | Manrope, as above | made from `Manrope-Variable.ttf` with fontTools 4.69.1, command below | `338c6b60ac076f0e6244bdcbd6c82e4f8dcf759ee331df36dae6984723b04b9e` |
| `NotoSerif-Regular.ttf` | Noto Serif, 2022 The Noto Project Authors | [release NotoSerif-v2.015](https://github.com/notofonts/latin-greek-cyrillic/releases/tag/NotoSerif-v2.015), `NotoSerif/unhinted/ttf/` | `a15cfbbc1539d707115111d672d590a3d70d4f74b4c0a315956da20ae19a14e1` |
| `JetBrainsMonoNL-Regular.ttf` | JetBrains Mono without ligatures, 2020 The JetBrains Mono Project Authors | [release v2.304](https://github.com/JetBrains/JetBrainsMono/releases/tag/v2.304), `fonts/ttf/` | `fb3b2575d7b0657359707993288f12a7360344d39387bb26050e276d61f6bd2a` |

The licences are `OFL.txt` from the same releases (`NotoSerif-OFL.txt`, `JetBrainsMono-OFL.txt`).

```sh
fonttools varLib.instancer Manrope-Variable.ttf wght=400 --static --update-name-table --no-recalc-timestamp -o Manrope-Regular.ttf
```
