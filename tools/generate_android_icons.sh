#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail

if ! command -v rsvg-convert >/dev/null 2>&1; then
  echo 'rsvg-convert is required to generate Doxa icons. Install the librsvg command-line tools and rerun this script.' >&2
  exit 1
fi

cd "$(dirname "${BASH_SOURCE[0]}")/.."
brand=assets/brand
res=app/android/app/src/main/res
flutter_brand=app/assets/brand

render() {
  local size=$1 output=$2
  shift 2
  rsvg-convert --width "$size" --height "$size" --output "$output" "$@"
}

# The legacy icons show what a launcher shows of the adaptive one: the central
# 72 of 108 units, on the same purple tile with the given corner radius.
legacy_icon() {
  sed -e 's/viewBox="0 0 108 108"/viewBox="18 18 72 72"/' \
      -e "/^<svg /a\\  <rect x=\"18\" y=\"18\" width=\"72\" height=\"72\" rx=\"$1\" fill=\"#7048E8\"/>" \
      "$brand/doxa-android-foreground.svg"
}

# Density multipliers in half steps (mdpi is 2/2, hdpi is 3/2).
for profile in mdpi:2 hdpi:3 xhdpi:4 xxhdpi:6 xxxhdpi:8; do
  density=${profile%:*}
  scale=${profile#*:}
  mipmap="$res/mipmap-$density"
  drawable="$res/drawable-$density"
  mkdir -p "$mipmap" "$drawable"
  legacy_icon 16 | render "$((48 * scale / 2))" "$mipmap/ic_launcher.png"
  legacy_icon 36 | render "$((48 * scale / 2))" "$mipmap/ic_launcher_round.png"
  render "$((108 * scale / 2))" "$mipmap/ic_launcher_foreground.png" "$brand/doxa-android-foreground.svg"
  render "$((108 * scale / 2))" "$mipmap/ic_launcher_monochrome.png" "$brand/doxa-android-mono.svg"
  # A transparent 288 dp canvas with artwork inside the 192 dp splash mask.
  render "$((288 * scale / 2))" "$drawable/doxa_splash.png" "$brand/doxa-adaptive-foreground.svg"
done

mkdir -p "$flutter_brand/2.0x" "$flutter_brand/3.0x"
render 96 "$flutter_brand/doxa-glyph.png" "$brand/doxa-glyph.svg"
render 192 "$flutter_brand/2.0x/doxa-glyph.png" "$brand/doxa-glyph.svg"
render 288 "$flutter_brand/3.0x/doxa-glyph.png" "$brand/doxa-glyph.svg"
