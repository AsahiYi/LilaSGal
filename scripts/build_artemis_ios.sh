#!/usr/bin/env bash
set -euo pipefail

# Build zero-GPL MPL-2.0 Artemis Engine (`artemis.framework`) for iOS device or simulator
# from the pinned `engines/manifest.json` entry (`Project-Shinkirou/art3m1s-core`).
#
# Usage:
#   ./scripts/build_artemis_ios.sh                   # default: aarch64-apple-ios (device)
#   ./scripts/build_artemis_ios.sh x86_64-apple-ios  # Intel macOS iOS Simulator

TARGET="${1:-aarch64-apple-ios}"
case "${TARGET}" in
  aarch64-apple-ios)
    IS_SIMULATOR=0
    SUPPORTED_PLATFORM="iPhoneOS"
    VCPKG_TRIPLET="arm64-ios"
    SIM_ARCHIVE_NAME=""
    ;;
  x86_64-apple-ios)
    IS_SIMULATOR=1
    SUPPORTED_PLATFORM="iPhoneSimulator"
    VCPKG_TRIPLET="x64-ios"
    SIM_ARCHIVE_NAME="artemis-ios-sim-x86_64.tar.gz"
    ;;
  aarch64-apple-ios-sim)
    IS_SIMULATOR=1
    SUPPORTED_PLATFORM="iPhoneSimulator"
    VCPKG_TRIPLET="arm64-ios-sim"
    SIM_ARCHIVE_NAME="artemis-ios-sim-arm64.tar.gz"
    ;;
  *)
    echo "Unsupported TARGET: ${TARGET}" >&2
    exit 1
    ;;
esac

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="${ROOT_DIR}/engines/manifest.json"
WORK_DIR="${LILAS_ENGINE_WORK_DIR:-${ROOT_DIR}/build/engines/artemis}"
SRC_DIR="${WORK_DIR}/src"
OUT_ENGINES_DIR="${ROOT_DIR}/out/engines"
if [[ "${IS_SIMULATOR}" -eq 1 ]]; then
  VENDOR_FW_DIR="${ROOT_DIR}/ios/Vendor/SimFrameworks"
else
  VENDOR_FW_DIR="${ROOT_DIR}/ios/Vendor/Frameworks"
fi

mkdir -p "${WORK_DIR}" "${OUT_ENGINES_DIR}" "${VENDOR_FW_DIR}"
export CARGO_TARGET_DIR="${WORK_DIR}/cargo-target"

read -r REPO COMMIT ASSET_NAME < <(python3 -c '
import json, sys
m = json.load(open(sys.argv[1], encoding="utf-8"))
e = next(x for x in m["engines"] if x["id"] == "artemis")
print(e["repo"], e["commit"], e["asset_name"])
' "${MANIFEST}")
if [[ -n "${SIM_ARCHIVE_NAME}" ]]; then
  ASSET_NAME="${SIM_ARCHIVE_NAME}"
fi

echo "[artemis] Target: ${TARGET} (${SUPPORTED_PLATFORM})"
echo "[artemis] Repo:   ${REPO} @ ${COMMIT}"

if [[ ! -d "${SRC_DIR}/.git" ]]; then
  git clone --no-checkout "${REPO}" "${SRC_DIR}"
fi
(
  cd "${SRC_DIR}"
  git cat-file -e "${COMMIT}^{commit}" 2>/dev/null || git fetch --depth 1 origin "${COMMIT}" || git fetch origin "${COMMIT}"
  git checkout --force "${COMMIT}"
)

# Guard MetalFX weak_framework for Intel iOS Simulator (target triple x86_64-apple-ios lacks "-sim")
python3 - "${SRC_DIR}" << 'PY'
import pathlib, sys
src = pathlib.Path(sys.argv[1])
for p in [src / "build.rs", src / "crates/art3m1s-render/build.rs"]:
    if not p.exists():
        continue
    txt = p.read_text(encoding="utf-8")
    old = 'let simulator = target.contains("ios-sim") || target.contains("simulator");'
    new = 'let simulator = target.contains("ios-sim") || target.contains("simulator") || target == "x86_64-apple-ios";'
    if old in txt:
        p.write_text(txt.replace(old, new), encoding="utf-8")
PY

# Locate prebuilt static FFmpeg libraries from Shinki vcpkg cache
VCPKG_BASE="${SHINKI_EMU_WORK_ROOT:-${HOME}/.cache/shinki-krkr2-work}/vcpkg-installs"
FFMPEG_PREFIX="${FFMPEG_DIR:-}"
if [[ -z "${FFMPEG_PREFIX}" ]]; then
  FFMPEG_PREFIX="$(find "${VCPKG_BASE}" -maxdepth 3 -type d -path "*/${VCPKG_TRIPLET}-*/installed/${VCPKG_TRIPLET}" | head -n 1 || true)"
fi
if [[ -z "${FFMPEG_PREFIX}" || ! -d "${FFMPEG_PREFIX}/lib/pkgconfig" ]]; then
  echo "::error::[artemis] Prebuilt vcpkg FFmpeg prefix missing for ${VCPKG_TRIPLET} under ${VCPKG_BASE}" >&2
  exit 1
fi

export IPHONEOS_DEPLOYMENT_TARGET="17.0"
export PKG_CONFIG_ALLOW_CROSS=1
export PKG_CONFIG_PATH="${FFMPEG_PREFIX}/lib/pkgconfig"
export FFMPEG_DIR="${FFMPEG_PREFIX}"
CLANG_BIN="$(xcrun --sdk macosx --find clang)"
export LIBCLANG_PATH="${LIBCLANG_PATH:-$(dirname "$(dirname "${CLANG_BIN}")")/lib}"

RUST_TOOLCHAIN="${LILAS_RUST_TOOLCHAIN:-1.99.1}"
(
  cd "${SRC_DIR}"
  cargo "+${RUST_TOOLCHAIN}" build --release \
    --manifest-path crates/shinki-emu-art3m1s-core/Cargo.toml \
    --target "${TARGET}"
)

DYLIB_PATH="${CARGO_TARGET_DIR}/${TARGET}/release/libshinki_emu_art3m1s_core.dylib"
test -f "${DYLIB_PATH}"

FW_DIR="${VENDOR_FW_DIR}/artemis.framework"
rm -rf "${FW_DIR}"
mkdir -p "${FW_DIR}"
cp "${DYLIB_PATH}" "${FW_DIR}/artemis"
chmod 0755 "${FW_DIR}/artemis"
xcrun strip -x "${FW_DIR}/artemis" || true
xcrun install_name_tool -id "@rpath/artemis.framework/artemis" "${FW_DIR}/artemis"

cp "${SRC_DIR}/LICENSE" "${FW_DIR}/LICENSE-ARTEMIS"
cp "${SRC_DIR}/crates/shinki-emu-art3m1s-core/THIRD_PARTY_NOTICES.md" "${FW_DIR}/THIRD_PARTY_NOTICES.md"

cat > "${FW_DIR}/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>artemis</string>
    <key>CFBundleIdentifier</key>
    <string>com.lilasgal.engine.artemis</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>artemis</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleShortVersionString</key>
    <string>0.4.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>MinimumOSVersion</key>
    <string>17.0</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>${SUPPORTED_PLATFORM}</string>
    </array>
</dict>
</plist>
EOF

plutil -lint "${FW_DIR}/Info.plist"
xcrun otool -D "${FW_DIR}/artemis" | grep -Fq "@rpath/artemis.framework/artemis"
xcrun nm -gUj "${FW_DIR}/artemis" | grep -Fqx "_shinki_emu_query"

ARCHIVE_PATH="${OUT_ENGINES_DIR}/${ASSET_NAME}"
rm -f "${ARCHIVE_PATH}" "${ARCHIVE_PATH}.sha256"
tar -C "${VENDOR_FW_DIR}" -czf "${ARCHIVE_PATH}" artemis.framework
shasum -a 256 "${ARCHIVE_PATH}" | tee "${ARCHIVE_PATH}.sha256"
ls -lh "${FW_DIR}/artemis" "${ARCHIVE_PATH}"
echo "[artemis] SUCCESS: ${ARCHIVE_PATH}"
