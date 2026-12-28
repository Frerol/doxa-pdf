#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Builds the Tesseract pinned in tools/tesseract.lock from source, for the
# Android app, and lays it out under third_party/tesseract/ (git-ignored):
#
#   third_party/tesseract/jniLibs/<abi>/*.so   picked up by the Android build
#   third_party/tesseract/java/                the Java wrapper, compiled there
#   third_party/tesseract/assets/tessdata/     the Portuguese and English models
#
# Needs git, curl, ninja, the pinned Android NDK and CMake 3.18 or later (from
# the Android SDK or the PATH). About a minute per ABI on a desktop computer.
#
# Usage: tools/build_tesseract.sh [abi...]   (default: every ABI we release)
set -euo pipefail

cd "$(dirname "$0")/.."
LOCK=tools/tesseract.lock
OUT=third_party/tesseract
SRC="$OUT/.source"
if (($# > 0)); then abis=("$@"); else abis=(arm64-v8a armeabi-v7a x86_64); fi

pin() { awk -v k="$1" '$1 == k { print $2 }' "$LOCK"; }
fail() { echo "error: $*" >&2; exit 1; }

commit=$(pin commit)
key=$(cat "$LOCK" "$0" tools/tesseract/AndroidNdkModules.cmake | sha256sum | cut -d' ' -f1)
fresh() { [[ -f "$1" && "$(cat "$1")" == "$key" ]]; }

if ! fresh "$OUT/.stamp-common"; then
  # The commit hash also verifies the source.
  if [[ "$(git -C "$SRC" rev-parse HEAD 2>/dev/null)" != "$commit" || ! -d "$SRC/.git" ]]; then
    echo "Fetching Tesseract4Android $(pin wrapper) (${commit:0:10})..."
    rm -rf "$SRC" && mkdir -p "$SRC"
    git -C "$SRC" init -q
    git -C "$SRC" fetch -q --depth 1 https://github.com/adaptech-cz/Tesseract4Android.git "$commit"
    git -C "$SRC" checkout -q FETCH_HEAD
    [[ "$(git -C "$SRC" rev-parse HEAD)" == "$commit" ]] || fail "unexpected source commit"
  fi

  cpp="$SRC/tesseract4android/src/main/cpp"
  version=$(cat "$cpp/tesseract/src/VERSION")
  [[ "$version" == "$(pin tesseract)" ]] || fail "the source has Tesseract $version, not $(pin tesseract)"

  licenses=app/assets/licenses/tesseract
  for pair in tesseract/src/LICENSE:tesseract.txt leptonica/src/leptonica-license.txt:leptonica.txt \
    libjpeg/src/README:libjpeg.txt libpng/src/LICENSE:libpng.txt; do
    cmp -s "$cpp/${pair%%:*}" "$licenses/${pair##*:}" ||
      fail "$licenses/${pair##*:} differs from $cpp/${pair%%:*}"
  done

  rm -rf "$OUT/java" && mkdir -p "$OUT/java/cz/adaptech/tesseract4android"
  cp -r "$SRC/tesseract4android/src/main/java/com" "$OUT/java/com"
  # Gradle generates this class in the upstream build.
  cat > "$OUT/java/cz/adaptech/tesseract4android/BuildConfig.java" <<'JAVA'
package cz.adaptech.tesseract4android;

public final class BuildConfig {
  public static final String FLAVOR = "standard";

  private BuildConfig() {}
}
JAVA

  models="$OUT/assets/tessdata"
  mkdir -p "$models"
  for model in por.traineddata eng.traineddata; do
    sum="$(pin "$model")  $models/$model"
    if ! sha256sum -c --status <<<"$sum" 2>/dev/null; then
      echo "Downloading $model..."
      curl -fsSL --retry 3 -o "$models/$model" \
        "https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/$(pin tessdata)/$model"
      sha256sum -c --status <<<"$sum" || { rm -f "$models/$model"; fail "checksum mismatch for $model"; }
    fi
  done
  echo "$key" > "$OUT/.stamp-common"
fi

for abi in "${abis[@]}"; do
  if fresh "$OUT/.stamp-$abi"; then
    echo "Tesseract $(pin tesseract) ($abi) is up to date."
    continue
  fi
  sdk="${ANDROID_HOME:-$HOME/Android/Sdk}"
  ndk="$sdk/ndk/$(pin ndk)"
  [[ -d "$ndk" ]] || fail "NDK $(pin ndk) not found in $sdk/ndk (sdkmanager 'ndk;$(pin ndk)')"
  tools=$(printf '%s\n' "$sdk"/cmake/*/bin | sort -V | tail -n 1)
  [[ -d "$tools" ]] && export PATH="$PATH:$tools"
  cmake=${CMAKE:-cmake}
  command -v "$cmake" >/dev/null || fail "CMake not found (sdkmanager 'cmake;3.22.1')"
  command -v ninja >/dev/null || fail "ninja not found (sdkmanager 'cmake;3.22.1' has it)"

  echo "Building Tesseract $(pin tesseract) ($abi)..."
  build="$OUT/.build/$abi"
  rm -rf "$build" && mkdir -p "$build"
  # Android 10 is the oldest version the app runs on. The prefix map keeps
  # local paths out of the libraries.
  if ! {
    "$cmake" -S "$SRC/tesseract4android/src/main/cpp" -B "$build" -G Ninja \
      -DCMAKE_TOOLCHAIN_FILE="$ndk/build/cmake/android.toolchain.cmake" \
      -DCMAKE_MODULE_PATH="$PWD/tools/tesseract" -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
      -DCMAKE_ANDROID_NDK="$ndk" -DANDROID_ABI="$abi" -DANDROID_PLATFORM=android-29 \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_C_FLAGS="-ffile-prefix-map=$PWD=." -DCMAKE_CXX_FLAGS="-ffile-prefix-map=$PWD=." &&
      ninja -C "$build" jpeg pngx leptonica tesseract
  } > "$build.log" 2>&1; then
    tail -n 40 "$build.log" >&2
    fail "the build failed; the whole log is in $build.log"
  fi
  mkdir -p "$OUT/jniLibs/$abi"
  for lib in libjpeg/libjpeg libpng/libpngx leptonica/libleptonica tesseract/libtesseract; do
    "$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip" --strip-unneeded \
      -o "$OUT/jniLibs/$abi/${lib##*/}.so" "$build/$lib.so"
  done
  rm -rf "$build"
  echo "$key" > "$OUT/.stamp-$abi"
done
