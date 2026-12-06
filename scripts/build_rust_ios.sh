#!/usr/bin/env bash
set -euo pipefail

# Build Rust `lilas-core` static libraries and package `ios/Vendor/LilaSCore.xcframework`.
# Usage:
#   ./scripts/build_rust_ios.sh device     # arm64 iOS device only (fastest for IPA)
#   ./scripts/build_rust_ios.sh simulator  # arm64 iOS simulator only
#   ./scripts/build_rust_ios.sh both       # device + simulator universal XCFramework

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
  echo "[lilas-core] Building aarch64-apple-ios-sim (release)..."
  rustup target add aarch64-apple-ios-sim >/dev/null 2>&1 || true
  cargo build --manifest-path "${RUST_DIR}/Cargo.toml" --release --target aarch64-apple-ios-sim -p lilas-core
  XCF_ARGS+=(
    -library "${RUST_DIR}/target/aarch64-apple-ios-sim/release/liblilas_core.a"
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
