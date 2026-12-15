#!/usr/bin/env bash
set -euo pipefail

# Build author-authorized CrySirror 2D VN/RPG unified core (`crysirror.framework`) for iOS device or simulator
# from the pinned `engines/manifest.json` entry (`Project-Shinkirou/CrySirror`).
# Disables `unity-player` to avoid 3D bloat while shipping 18+ 2D VN & RPG engines (Ren'Py, CatSystem2, QLIE,
# WillPlus, System4, System-NNN, Circus, LiveMaker, Majiro, Musica, N2System, Malie, ExHibit, RGSS, RPG2k, WOLF, Flash).
#
# Usage:
#   ./scripts/build_crysirror_ios.sh                   # default: aarch64-apple-ios (device)
#   ./scripts/build_crysirror_ios.sh x86_64-apple-ios  # Intel macOS iOS Simulator

TARGET="${1:-aarch64-apple-ios}"
case "${TARGET}" in
  aarch64-apple-ios)
    IS_SIMULATOR=0
    SDK_NAME="iphoneos"
    ARCH_FLAG="arm64"
    MIN_FLAG="-mios-version-min=17.0"
    SUPPORTED_PLATFORM="iPhoneOS"
    SIM_ARCHIVE_NAME=""
    ;;
  x86_64-apple-ios)
    IS_SIMULATOR=1
    SDK_NAME="iphonesimulator"
    ARCH_FLAG="x86_64"
    MIN_FLAG="-mios-simulator-version-min=17.0"
    SUPPORTED_PLATFORM="iPhoneSimulator"
    SIM_ARCHIVE_NAME="crysirror-ios-sim-x86_64.tar.gz"
    ;;
  aarch64-apple-ios-sim)
    IS_SIMULATOR=1
    SDK_NAME="iphonesimulator"
    ARCH_FLAG="arm64"
    MIN_FLAG="-mios-simulator-version-min=17.0"
    SUPPORTED_PLATFORM="iPhoneSimulator"
    SIM_ARCHIVE_NAME="crysirror-ios-sim-arm64.tar.gz"
    ;;
  *)
    echo "Unsupported TARGET: ${TARGET}" >&2
    exit 1
    ;;
esac

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="${ROOT_DIR}/engines/manifest.json"
WORK_DIR="${LILAS_ENGINE_WORK_DIR:-${ROOT_DIR}/build/engines/crysirror}"
SRC_DIR="${WORK_DIR}/src"
OUT_ENGINES_DIR="${ROOT_DIR}/out/engines"
if [[ "${IS_SIMULATOR}" -eq 1 ]]; then
  VENDOR_FW_DIR="${ROOT_DIR}/ios/Vendor/SimFrameworks"
else
  VENDOR_FW_DIR="${ROOT_DIR}/ios/Vendor/Frameworks"
fi

mkdir -p "${WORK_DIR}" "${OUT_ENGINES_DIR}" "${VENDOR_FW_DIR}"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-${WORK_DIR}/target}"

read -r REPO COMMIT ASSET_NAME < <(python3 -c '
import json, sys
m = json.load(open(sys.argv[1], encoding="utf-8"))
e = next(x for x in m["engines"] if x["id"] == "crysirror")
print(e["repo"], e["commit"], e["asset_name"])
' "${MANIFEST}")
if [[ -n "${SIM_ARCHIVE_NAME}" ]]; then
  ASSET_NAME="${SIM_ARCHIVE_NAME}"
fi

echo "[crysirror] Target: ${TARGET} (${SUPPORTED_PLATFORM})"
echo "[crysirror] Repo:   ${REPO} @ ${COMMIT}"

if [[ ! -d "${SRC_DIR}/.git" ]]; then
  git clone --no-checkout "${REPO}" "${SRC_DIR}"
fi
(
  cd "${SRC_DIR}"
  git cat-file -e "${COMMIT}^{commit}" 2>/dev/null || git fetch --depth 1 origin "${COMMIT}" || git fetch origin "${COMMIT}"
  git checkout --force "${COMMIT}"
)

# Disable unity-player feature in crysirror-shinkiemu to keep binary focused on 2D VN/RPG engines
python3 - "${SRC_DIR}" << 'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1]) / "crates/crysirror-shinkiemu/Cargo.toml"
txt = p.read_text(encoding="utf-8")
old = 'crysirror-launch = { path = "../crysirror-launch", features = ["unity-player"] }'
new = 'crysirror-launch = { path = "../crysirror-launch" }'
if old in txt:
    p.write_text(txt.replace(old, new), encoding="utf-8")
PY

SDK_PATH="$(xcrun --sdk "${SDK_NAME}" --show-sdk-path)"
CC_BIN="$(xcrun --sdk "${SDK_NAME}" --find clang)"
CXX_BIN="$(xcrun --sdk "${SDK_NAME}" --find clang++)"
AR_BIN="$(xcrun --sdk "${SDK_NAME}" --find ar)"
TRIPLE_ENV="$(echo "${TARGET}" | tr '-' '_')"
TRIPLE_UPPER="$(echo "${TRIPLE_ENV}" | tr '[:lower:]' '[:upper:]')"

export IPHONEOS_DEPLOYMENT_TARGET="17.0"
unset SDKROOT
if [[ -z "${JAVA_HOME:-}" && -x "/Volumes/Build/tools/jre21/Contents/Home/bin/java" ]]; then
  export JAVA_HOME="/Volumes/Build/tools/jre21/Contents/Home"
  export PATH="${JAVA_HOME}/bin:${PATH}"
fi
export "CC_${TRIPLE_ENV}=${CC_BIN}"
export "CXX_${TRIPLE_ENV}=${CXX_BIN}"
export "AR_${TRIPLE_ENV}=${AR_BIN}"
export "CFLAGS_${TRIPLE_ENV}=-arch ${ARCH_FLAG} -isysroot ${SDK_PATH} ${MIN_FLAG}"
export "CXXFLAGS_${TRIPLE_ENV}=-arch ${ARCH_FLAG} -isysroot ${SDK_PATH} ${MIN_FLAG}"
export "CARGO_TARGET_${TRIPLE_UPPER}_LINKER=${CC_BIN}"
export "CARGO_TARGET_${TRIPLE_UPPER}_RUSTFLAGS=-C link-arg=-arch -C link-arg=${ARCH_FLAG} -C link-arg=-isysroot -C link-arg=${SDK_PATH} -C link-arg=${MIN_FLAG} -C link-arg=-Wl,-install_name,@rpath/crysirror.framework/crysirror"

BUILD_JOBS="${LILAS_CRYSIRROR_JOBS:-2}"

(
  cd "${SRC_DIR}"
  cargo rustc -j "${BUILD_JOBS}" --release --target "${TARGET}" -p crysirror-shinkiemu -- -C lto=off
)

DYLIB_PATH="${CARGO_TARGET_DIR}/${TARGET}/release/libshinki_emu_crysirror.dylib"
test -f "${DYLIB_PATH}"

FW_DIR="${VENDOR_FW_DIR}/crysirror.framework"
rm -rf "${FW_DIR}"
mkdir -p "${FW_DIR}"
cp "${DYLIB_PATH}" "${FW_DIR}/crysirror"
chmod 0755 "${FW_DIR}/crysirror"
xcrun strip -x "${FW_DIR}/crysirror" || true
xcrun install_name_tool -id "@rpath/crysirror.framework/crysirror" "${FW_DIR}/crysirror"

[[ -f "${SRC_DIR}/LICENSE" ]] && cp "${SRC_DIR}/LICENSE" "${FW_DIR}/LICENSE-CRYSIRROR"

cat > "${FW_DIR}/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>crysirror</string>
    <key>CFBundleIdentifier</key>
    <string>com.lilasgal.engine.crysirror</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>crysirror</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleShortVersionString</key>
    <string>0.2.0</string>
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
xcrun otool -D "${FW_DIR}/crysirror" | grep -Fq "@rpath/crysirror.framework/crysirror"
xcrun nm -gUj "${FW_DIR}/crysirror" | grep -Fqx "_shinki_emu_query"

if command -v tar >/dev/null 2>&1; then
  tar -czf "${OUT_ENGINES_DIR}/${ASSET_NAME}" -C "${VENDOR_FW_DIR}" crysirror.framework
fi
echo "[crysirror] Done: ${FW_DIR} ($(du -sh "${FW_DIR}" | awk '{print $1}'))"
