#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/src/BlockGuard.mm"
OUT_DIR="$ROOT/build"
OUT="$OUT_DIR/BlockGuard.dylib"

if ! command -v xcrun >/dev/null 2>&1; then
  echo "build_dylib.sh requires macOS with Xcode command line tools (xcrun clang++ iphoneos SDK)."
  exit 1
fi

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
mkdir -p "$OUT_DIR"

xcrun --sdk iphoneos clang++ \
  -arch arm64 \
  -target arm64-apple-ios15.0 \
  -isysroot "$SDK" \
  -std=c++17 \
  -fobjc-arc \
  -fmodules \
  -O2 \
  -Wall -Wextra \
  -Wno-unused-parameter \
  -Wno-deprecated-declarations \
  -dynamiclib \
  -install_name "@rpath/BlockGuard.dylib" \
  -o "$OUT" \
  "$SRC" \
  -framework Foundation \
  -framework UIKit \
  -framework QuartzCore \
  -framework CoreGraphics

xcrun codesign --force --sign - --timestamp=none "$OUT"
echo "[+] built: $OUT"
file "$OUT" 2>/dev/null || true
