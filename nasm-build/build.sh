#!/usr/bin/env bash
set -euo pipefail

NASM_VERSION="${NASM_VERSION:-2.16.03}"
MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-11.0}"
export MACOSX_DEPLOYMENT_TARGET

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
OUT_DIR="$SCRIPT_DIR/../nasm"
OUT_BIN="$OUT_DIR/nasm"
TARBALL_URL="https://www.nasm.us/pub/nasm/releasebuilds/${NASM_VERSION}/nasm-${NASM_VERSION}.tar.xz"

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/nasm-build.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

TARBALL="$WORK_DIR/nasm-${NASM_VERSION}.tar.xz"
echo "Downloading NASM ${NASM_VERSION} from ${TARBALL_URL}..."
curl -fSL -o "$TARBALL" "$TARBALL_URL"

NCPU="$(sysctl -n hw.ncpu)"

build_arch() {
    local arch="$1"
    local src_dir="$WORK_DIR/$arch"
    mkdir -p "$src_dir"
    tar -xJf "$TARBALL" -C "$src_dir" --strip-components=1

    echo "Building NASM ${NASM_VERSION} for ${arch} (macOS ${MACOSX_DEPLOYMENT_TARGET}+)..."
    (
        cd "$src_dir"
        CFLAGS="-O2 -arch ${arch} -mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET}" \
        LDFLAGS="-arch ${arch} -mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET}" \
            ./configure
        make -j"$NCPU" nasm
    )
}

build_arch arm64
build_arch x86_64

mkdir -p "$OUT_DIR"
lipo -create \
    "$WORK_DIR/arm64/nasm" \
    "$WORK_DIR/x86_64/nasm" \
    -output "$OUT_BIN"
strip -x "$OUT_BIN"
chmod +x "$OUT_BIN"

echo "Installed universal NASM to $OUT_BIN"
file "$OUT_BIN"
otool -arch all -L "$OUT_BIN"
"$OUT_BIN" --version
