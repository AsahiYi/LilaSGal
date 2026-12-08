#!/usr/bin/env bash
set -euo pipefail

# Build Rust `lilas-core` static libraries and package `ios/Vendor/LilaSCore.xcframework`.
# Usage:
#   ./scripts/build_rust_ios.sh device     # arm64 iOS device only (fastest for IPA)
#   ./scripts/build_rust_ios.sh simulator  # host-arch iOS simulator only (x86_64 on Intel, arm64 on Apple Silicon)
#   ./scripts/build_rust_ios.sh both       # device + host-arch simulator XCFramework

MODE="${1:-device}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
RUST_DIR="${ROOT_DIR}/rust"
HEADERS_DIR="${RUST_DIR}/lilas-core/include"
OUT_XCF="${ROOT_DIR}/ios/Vendor/LilaSCore.xcframework"

mkdir -p "${ROOT_DIR}/ios/Vendor"
rm -rf "${OUT_XCF}"

export IPHONEOS_DEPLOYMENT_TARGET="17.0"

XCF_ARGS=()

if [[ "${MODE}" == "device" || "${MODE}" == "both" ]]; then
  echo "[lilas-core] Building aarch64-apple-ios (release)..."
  rustup target add aarch64-apple-ios >/dev/null 2>&1 || true
  cargo build --manifest-path "${RUST_DIR}/Cargo.toml" --release --target aarch64-apple-ios -p lilas-core
  XCF_ARGS+=(
    -library "${RUST_DIR}/target/aarch64-apple-ios/release/liblilas_core.a"
    -headers "${HEADERS_DIR}"
  )
fi

if [[ "${MODE}" == "simulator" || "${MODE}" == "both" ]]; then
  SIM_ARCH="${LILAS_SIM_ARCH:-$(uname -m)}"
  if [[ "${SIM_ARCH}" == "x86_64" ]]; then
    SIM_TARGET="x86_64-apple-ios"
  else
    SIM_TARGET="aarch64-apple-ios-sim"
  fi
  echo "[lilas-core] Building ${SIM_TARGET} (release)..."
  rustup target add "${SIM_TARGET}" >/dev/null 2>&1 || true
  cargo build --manifest-path "${RUST_DIR}/Cargo.toml" --release --target "${SIM_TARGET}" -p lilas-core
  XCF_ARGS+=(
    -library "${RUST_DIR}/target/${SIM_TARGET}/release/liblilas_core.a"
    -headers "${HEADERS_DIR}"
  )
fi

if [[ "${#XCF_ARGS[@]}" -eq 0 ]]; then
  echo "Unknown mode: ${MODE} (expected: device | simulator | both)" >&2
  exit 1
fi

echo "[lilas-core] Creating XCFramework -> ${OUT_XCF}"
xcodebuild -create-xcframework "${XCF_ARGS[@]}" -output "${OUT_XCF}"
echo "[lilas-core] Done."
