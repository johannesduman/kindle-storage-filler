#!/usr/bin/env bash
# build_app.sh - Builds the macOS KindleFill.app bundle + C helpers (MTP and USB Mass Storage).
# Stages and signs in /tmp to avoid iCloud Drive (fileproviderd) xattr detritus
# when the repository lives inside ~/Documents or ~/Desktop.
# With KINDLEFILL_DEPS=<dir> (see build_deps.sh) the app is universal and contains libmtp and libusb.
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Johannes Duman
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/KindleFill.app"
STAGE_DIR="/tmp/kindlefill_stage_$$"
STAGE_APP="$STAGE_DIR/KindleFill.app"
CONTENTS="$STAGE_APP/Contents"
MACOS_DIR="$CONTENTS/MacOS"
HELPERS_DIR="$CONTENTS/Helpers"
RESOURCES_DIR="$CONTENTS/Resources"

cleanup() {
  rm -rf "$STAGE_DIR"
}
trap cleanup EXIT

BREW_PREFIX="$(brew --prefix 2>/dev/null || true)"
LIBMTP_PREFIX="$(brew --prefix libmtp 2>/dev/null || echo "$BREW_PREFIX")"
ARCHS=("$(uname -m)")
RPATH=()
TOOLS_DIR="$BUILD_DIR"
if [[ -n "${KINDLEFILL_DEPS:-}" ]]; then
  LIBMTP_PREFIX="$KINDLEFILL_DEPS"
  BREW_PREFIX="$KINDLEFILL_DEPS"
  ARCHS=(arm64 x86_64)
  TOOLS_DIR="$STAGE_DIR" # these find libmtp only inside the app, keep build/ for the standalone tools
  RPATH=(-Wl,-rpath,@executable_path/../Frameworks)
  export MACOSX_DEPLOYMENT_TARGET=13.0
fi
ARCH_FLAGS=()
for arch in "${ARCHS[@]}"; do ARCH_FLAGS+=(-arch "$arch"); done

mkdir -p "$BUILD_DIR" "$MACOS_DIR" "$HELPERS_DIR" "$RESOURCES_DIR"
MODULE_CACHE="$BUILD_DIR/.module-cache"
mkdir -p "$MODULE_CACHE"
export CLANG_MODULE_CACHE_PATH="$MODULE_CACHE"

echo "==> Building C helpers..."
for tool in kindlefill kindleclean kindlels; do
  cc -O2 -std=c11 -Wall -Wextra -Werror "${ARCH_FLAGS[@]}" ${RPATH[@]+"${RPATH[@]}"} \
    "$ROOT_DIR/mtp-core/$tool.c" \
    -o "$TOOLS_DIR/$tool" \
    -I"$LIBMTP_PREFIX/include" \
    -I"$BREW_PREFIX/include" \
    -I"$BREW_PREFIX/include/libmtp" \
    -L"$LIBMTP_PREFIX/lib" \
    -L"$BREW_PREFIX/lib" \
    -lmtp
  cp "$TOOLS_DIR/$tool" "$HELPERS_DIR/$tool"
done

echo "==> Generating macOS app icon..."
swift -module-cache-path "$MODULE_CACHE" "$ROOT_DIR/scripts/generate_icon.swift" "$RESOURCES_DIR/AppIcon.icns"

echo "==> Compiling SwiftUI macOS GUI (${ARCHS[*]}, macOS 13.0+)..."
SDK_PATH="$(xcrun --show-sdk-path)"
SLICES=()
for arch in "${ARCHS[@]}"; do
  swiftc -O \
    -parse-as-library \
    -module-cache-path "$MODULE_CACHE" \
    -target "${arch}-apple-macos13.0" \
    -sdk "$SDK_PATH" \
    -framework SwiftUI \
    -framework AppKit \
    -framework IOKit \
    "$ROOT_DIR"/app/Sources/*.swift \
    -o "$STAGE_DIR/KindleFill-$arch"
  SLICES+=("$STAGE_DIR/KindleFill-$arch")
done
lipo -create "${SLICES[@]}" -output "$MACOS_DIR/KindleFill"

if [[ -n "${KINDLEFILL_DEPS:-}" ]]; then
  mkdir -p "$CONTENTS/Frameworks"
  cp "$KINDLEFILL_DEPS"/lib/libusb-1.0.0.dylib "$KINDLEFILL_DEPS"/lib/libmtp.9.dylib "$CONTENTS/Frameworks/"
  cp -R "$KINDLEFILL_DEPS/licenses" "$RESOURCES_DIR/licenses"
  cp "$ROOT_DIR/LICENSE" "$RESOURCES_DIR/licenses/KindleFill-LICENSE.txt"
fi

cp "$ROOT_DIR/app/Info.plist" "$CONTENTS/Info.plist"

if command -v codesign >/dev/null 2>&1; then
  echo "==> Ad-hoc signing KindleFill.app (inside-out)..."
  if [[ -n "${KINDLEFILL_DEPS:-}" ]]; then
    codesign --force --sign - "$CONTENTS"/Frameworks/*.dylib
  fi
  for tool in kindlefill kindleclean kindlels; do
    codesign --force --sign - "$HELPERS_DIR/$tool"
  done
  codesign --force --sign - "$STAGE_APP"
  codesign --verify --deep --strict "$STAGE_APP"
fi

rm -rf "$APP_BUNDLE"
ditto --norsrc "$STAGE_APP" "$APP_BUNDLE"

echo "==> Done: $APP_BUNDLE"
