#!/usr/bin/env bash
# build_deps.sh - Builds universal libusb and libmtp for macOS 13+ from pinned sources.
# Needed for the download only: Homebrew's libraries target the build machine's macOS and CPU.
# Usage: scripts/build_deps.sh   (result: build/deps/universal)
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Johannes Duman
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DEPS_DIR="$ROOT_DIR/build/deps"
OUT="$DEPS_DIR/universal"

USB_VERSION=1.0.30
USB_SHA256=fea36f34f9156400209595e300840767ab1a385ede1dc7ee893015aea9c6dbaf
USB_URL="https://github.com/libusb/libusb/releases/download/v$USB_VERSION/libusb-$USB_VERSION.tar.bz2"
MTP_VERSION=1.1.23
MTP_SHA256=74a2b6e8cb4a0304e95b995496ea3ac644c29371649b892b856e22f12a0bdeed
MTP_URL="https://downloads.sourceforge.net/project/libmtp/libmtp/$MTP_VERSION/libmtp-$MTP_VERSION.tar.gz"

fetch() { # url sha256 file
  [[ -f "$3" ]] || curl -fsSL --retry 3 -o "$3" "$1"
  echo "$2  $3" | shasum -a 256 -c - >/dev/null || { echo "Checksum mismatch: $3" >&2; rm -f "$3"; exit 1; }
}

build_arch() { # arch
  local arch=$1 host prefix="$DEPS_DIR/$1/prefix"
  [[ $arch == arm64 ]] && host=aarch64-apple-darwin || host=x86_64-apple-darwin
  rm -rf "${DEPS_DIR:?}/$arch"
  mkdir -p "$DEPS_DIR/$arch"
  cd "$DEPS_DIR/$arch"
  tar -xf "$DEPS_DIR/libusb.tar.bz2"
  tar -xf "$DEPS_DIR/libmtp.tar.gz"
  export MACOSX_DEPLOYMENT_TARGET=13.0
  export CFLAGS="-O2 -arch $arch -mmacosx-version-min=13.0"
  export LDFLAGS="-arch $arch -mmacosx-version-min=13.0 -Wl,-headerpad_max_install_names"
  (cd "libusb-$USB_VERSION" &&
    ./configure --host=$host --prefix="$prefix" --disable-static --disable-dependency-tracking &&
    make -j2 && make install)
  (cd "libmtp-$MTP_VERSION" &&
    PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig" ./configure --host=$host --prefix="$prefix" \
      --disable-static --disable-mtpz --disable-dependency-tracking --with-udev="$prefix/udev" &&
    make -j2 && make install)
}

mkdir -p "$DEPS_DIR"
fetch "$USB_URL" "$USB_SHA256" "$DEPS_DIR/libusb.tar.bz2"
fetch "$MTP_URL" "$MTP_SHA256" "$DEPS_DIR/libmtp.tar.gz"

echo "==> Building libusb $USB_VERSION and libmtp $MTP_VERSION (arm64, x86_64)..."
build_arch arm64 >"$DEPS_DIR/arm64.log" 2>&1 & arm=$!
build_arch x86_64 >"$DEPS_DIR/x86_64.log" 2>&1 & intel=$!
wait "$arm" || { tail -30 "$DEPS_DIR/arm64.log" >&2; kill "$intel" 2>/dev/null; exit 1; }
wait "$intel" || { tail -30 "$DEPS_DIR/x86_64.log" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT/lib" "$OUT/licenses"
cp -R "$DEPS_DIR/arm64/prefix/include" "$OUT/include"
for lib in libusb-1.0.0.dylib libmtp.9.dylib; do
  lipo -create "$DEPS_DIR/arm64/prefix/lib/$lib" "$DEPS_DIR/x86_64/prefix/lib/$lib" -output "$OUT/lib/$lib"
  install_name_tool -id "@rpath/$lib" "$OUT/lib/$lib" 2>/dev/null
done
for arch in arm64 x86_64; do
  install_name_tool -change "$DEPS_DIR/$arch/prefix/lib/libusb-1.0.0.dylib" \
    "@rpath/libusb-1.0.0.dylib" "$OUT/lib/libmtp.9.dylib" 2>/dev/null
done
ln -s libmtp.9.dylib "$OUT/lib/libmtp.dylib"
cp "$DEPS_DIR/arm64/libusb-$USB_VERSION/COPYING" "$OUT/licenses/libusb-COPYING.txt"
cp "$DEPS_DIR/arm64/libmtp-$MTP_VERSION/COPYING" "$OUT/licenses/libmtp-COPYING.txt"
cat >"$OUT/licenses/README.txt" <<EOF
KindleFill.app contains these unmodified libraries as separate files in Contents/Frameworks.
Both are licensed under the GNU LGPL 2.1 or later and can be replaced by your own builds.

libusb $USB_VERSION  source: $USB_URL
libmtp $MTP_VERSION  source: $MTP_URL

Build script: https://github.com/johannesduman/kindle-storage-filler/blob/main/scripts/build_deps.sh
EOF
echo "==> Done: $OUT"
