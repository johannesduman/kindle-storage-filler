#!/usr/bin/env bash
# build_dmg.sh - Builds the self-contained universal KindleFill.app and packs it into a disk image.
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Johannes Duman
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT_DIR/build/KindleFill.app"
fail() { echo "Error: $*" >&2; exit 1; }

"$ROOT_DIR/scripts/build_deps.sh"
KINDLEFILL_DEPS="$ROOT_DIR/build/deps/universal" "$ROOT_DIR/scripts/build_app.sh"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"

# Every binary: both CPU types, macOS 13, nothing outside the bundle and the system.
for bin in "$APP"/Contents/MacOS/* "$APP"/Contents/Helpers/* "$APP"/Contents/Frameworks/*; do
  [[ "$(lipo -archs "$bin" | tr " " "\n" | sort | xargs)" == "arm64 x86_64" ]] || fail "not universal: $bin"
  otool -l "$bin" | awk '/minos/ && $2 != "13.0" {exit 1}' || fail "not built for macOS 13: $bin"
  if otool -L "$bin" | grep '^[[:space:]]' | grep -vE '^[[:space:]](/usr/lib/|/System/|@rpath/)'; then
    fail "depends on files outside the app: $bin"
  fi
done
for tool in kindlefill kindleclean kindlels; do
  "$APP/Contents/Helpers/$tool" --version | grep -qF "$VERSION" || fail "$tool --version is not $VERSION"
done

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/KindleFill.app"
ln -s /Applications "$STAGE/Applications"
DMG="KindleFill-$VERSION.dmg"
mkdir -p "$ROOT_DIR/dist"
hdiutil create -quiet -volname "KindleFill $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$ROOT_DIR/dist/$DMG"
(cd "$ROOT_DIR/dist" && shasum -a 256 "$DMG" >"$DMG.sha256")
echo "==> Done: dist/$DMG"
