#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${1:-$ROOT_DIR/dist}"
WORK_DIR="${2:-$ROOT_DIR/build}"

mkdir -p "$OUT_DIR" "$WORK_DIR"

echo "==> Running host unit tests (-Wall -Wextra -Werror)"
xcrun clang -std=c11 -Wall -Wextra -Werror -O2 \
    "$ROOT_DIR/src/GMMotoPolicy.c" \
    "$ROOT_DIR/src/GMLiquidGlassMath.c" \
    "$ROOT_DIR/tests/GMMotoPolicyTests.c" \
    -lm \
    -o "$WORK_DIR/GMMotoPolicyTests"
"$WORK_DIR/GMMotoPolicyTests"

echo "==> Building GMapsMoto.dylib (arm64-apple-ios16.0, SwiftUI + ObjC -fno-objc-arc, -Wall -Wextra -Werror -Os)"
SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
SWIFT_LIB_DIR="$(dirname "$(xcrun --sdk iphoneos --find swiftc)")/../lib/swift/iphoneos"
DYLIB_OUT="$OUT_DIR/GMapsMoto.dylib"
SWIFT_OBJ="$WORK_DIR/GMAppleMapsHUD.o"

xcrun --sdk iphoneos swiftc \
    -target arm64-apple-ios16.0 \
    -sdk "$SDK_PATH" \
    -Osize \
    -parse-as-library \
    -emit-object \
    "$ROOT_DIR/src/GMAppleMapsHUD.swift" \
    -o "$SWIFT_OBJ"

xcrun --sdk iphoneos clang \
    -target arm64-apple-ios16.0 \
    -isysroot "$SDK_PATH" \
    -dynamiclib \
    -fno-objc-arc \
    -Wall -Wextra -Werror -Os \
    -install_name "@rpath/GMapsMoto.dylib" \
    -L"$SWIFT_LIB_DIR" \
    -L"$SDK_PATH/usr/lib/swift" \
    -Wl,-rpath,/usr/lib/swift \
    -framework Foundation \
    -framework UIKit \
    -framework SwiftUI \
    -framework CoreGraphics \
    -framework QuartzCore \
    -framework Security \
    -lobjc \
    "$SWIFT_OBJ" \
    "$ROOT_DIR/src/GMMotoPolicy.c" \
    "$ROOT_DIR/src/GMLiquidGlassMath.c" \
    "$ROOT_DIR/src/GMLiquidGlassUI.m" \
    "$ROOT_DIR/src/GMMotoHooks.m" \
    -o "$DYLIB_OUT"

echo "==> Ad-hoc signing and verifying GMapsMoto.dylib"
codesign --force --sign - "$DYLIB_OUT"
codesign --verify --strict --verbose=2 "$DYLIB_OUT"
otool -L "$DYLIB_OUT"
shasum -a 256 "$DYLIB_OUT"
