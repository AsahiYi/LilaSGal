#!/usr/bin/env bash
set -euo pipefail

# Build LilaSGal unsigned IPA (device) or simulator .app on macOS (local VM or GitHub Actions).
# Usage:
#   ./scripts/build_ipa_macos.sh device
#   ./scripts/build_ipa_macos.sh simulator

MODE="${1:-device}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
IOS_DIR="${ROOT_DIR}/ios"
OUT_DIR="${ROOT_DIR}/out"
BUILD_DIR="${IOS_DIR}/build/${MODE}"

mkdir -p "${OUT_DIR}" "${BUILD_DIR}"

# [Muse 2026-12-11] 构建前磁盘余量检查：IPA 构建吃磁盘（DerivedData、Rust target、framework 动辄数 GB），
# 磁盘满会在构建中途以奇怪错误失败；<20GB 直接拒绝并提示清理路径。
# df -k 在 macOS 与 Linux 下可用空间均为第 4 列（macOS 表头 Available、Linux 表头 Available），用 awk NR==2 取 $4，不假设其他格式。
_DISK_AVAIL_KB="$(df -k -P "${BUILD_DIR}" | awk 'NR==2 {print $4}')"
if [[ -n "${_DISK_AVAIL_KB}" ]] && [[ "${_DISK_AVAIL_KB}" -lt 20971520 ]]; then
  echo "::error::磁盘可用空间不足 20GB（当前约 $(( _DISK_AVAIL_KB / 1048576 ))GB），拒绝构建；请先清理 ios/build、build/engines/*/cargo-target、~/.cache/vcpkg 后再试。" >&2
  exit 1
fi
unset _DISK_AVAIL_KB

run_xcodebuild() {
  local log_file="${OUT_DIR}/xcodebuild.log"
  rm -f "${log_file}"
  set +e
  xcodebuild "$@" 2>&1 | tee "${log_file}"
  local rc="${PIPESTATUS[0]}"
  set -e
  if [[ "${rc}" -ne 0 ]]; then
    echo "xcodebuild failed with exit code ${rc}. Extracting key diagnostics:" >&2
    local err_lines
    err_lines="$(grep -E "(^| )(error:|fatal error:|ld: |Undefined symbol|Multiple commands produce|clang: error:|Command .* failed)" "${log_file}" | head -n 30 || true)"
    if [[ -n "${err_lines}" ]]; then
      while IFS= read -r line; do
        echo "::error::${line}"
      done <<< "${err_lines}"
    else
      tail -n 40 "${log_file}" | while IFS= read -r line; do
        echo "::error::${line}"
      done
    fi
    return "${rc}"
  fi
}

echo "[1/4] Building Rust core (mode=${MODE})..."
bash "${ROOT_DIR}/scripts/build_rust_ios.sh" "${MODE}"

echo "[2/4] Generating Xcode project via XcodeGen..."
if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen not found. Install via: brew install xcodegen" >&2
  exit 1
fi
(cd "${IOS_DIR}" && xcodegen generate)

if [[ "${MODE}" == "device" ]]; then
  echo "[3/4] Compiling iOS Release .app (unsigned)..."
  run_xcodebuild \
    -project "${IOS_DIR}/LilaSGal.xcodeproj" \
    -scheme LilaSGal \
    -configuration Release \
    -sdk iphoneos \
    -destination "generic/platform=iOS" \
    -derivedDataPath "${BUILD_DIR}/DerivedData" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    clean build

  APP_PATH="${BUILD_DIR}/DerivedData/Build/Products/Release-iphoneos/LilaSGal.app"
  if [[ ! -d "${APP_PATH}" ]]; then
    echo "Expected app bundle not found at ${APP_PATH}" >&2
    exit 1
  fi

  echo "[Verify] Checking packaged Info.plist Files-sharing flags..."
  /usr/libexec/PlistBuddy -c "Print :UIFileSharingEnabled" "${APP_PATH}/Info.plist" || true
  /usr/libexec/PlistBuddy -c "Print :LSSupportsOpeningDocumentsInPlace" "${APP_PATH}/Info.plist" || true

  echo "[4/4] Embedding engine frameworks (if present) and packaging unsigned IPA..."
  STAGE_DIR="${BUILD_DIR}/ipa_stage"
  rm -rf "${STAGE_DIR}"
  mkdir -p "${STAGE_DIR}/Payload"
  cp -R "${APP_PATH}" "${STAGE_DIR}/Payload/"

  FW_SRC_DIR="${IOS_DIR}/Vendor/Frameworks"
  if [[ -d "${FW_SRC_DIR}" ]]; then
    shopt -s nullglob
    FW_LIST=("${FW_SRC_DIR}"/*.framework)
    shopt -u nullglob
    if [[ "${#FW_LIST[@]}" -gt 0 ]]; then
      mkdir -p "${STAGE_DIR}/Payload/LilaSGal.app/Frameworks"
      if [[ "${ARIAS_REPACKAGE_FRAMEWORKS:-1}" == "1" ]] && [[ -f "${ROOT_DIR}/scripts/repackage_arias_frameworks.sh" ]]; then
        echo "  Lossless repackaging + stripping engine frameworks as AriaS*.framework..."
        if [[ "${ARIAS_STRIP_FRAMEWORKS:-1}" == "0" ]]; then
          bash "${ROOT_DIR}/scripts/repackage_arias_frameworks.sh" \
            "${FW_SRC_DIR}" \
            "${STAGE_DIR}/Payload/LilaSGal.app/Frameworks" \
            --no-strip
        else
          bash "${ROOT_DIR}/scripts/repackage_arias_frameworks.sh" \
            "${FW_SRC_DIR}" \
            "${STAGE_DIR}/Payload/LilaSGal.app/Frameworks"
        fi
      else
        for fw in "${FW_LIST[@]}"; do
          fw_name="$(basename "${fw}")"
          echo "  Embedding ${fw_name} into LilaSGal.app/Frameworks/"
          cp -R "${fw}" "${STAGE_DIR}/Payload/LilaSGal.app/Frameworks/"
          echo "  Ad-hoc signing ${fw_name} (iOS sideload / LiveContainer compatibility)..."
          codesign --force --timestamp=none --sign - "${STAGE_DIR}/Payload/LilaSGal.app/Frameworks/${fw_name}"
        done
      fi
    fi
  fi

  echo "[Verify] Ad-hoc signing LilaSGal.app and verifying bundle signature..."
  codesign --force --timestamp=none --sign - "${STAGE_DIR}/Payload/LilaSGal.app"
  codesign --verify --strict --deep "${STAGE_DIR}/Payload/LilaSGal.app"

  # [Muse 2026-12-13] 原 LilaSGal-unsigned.ipa；改名 AriaS，文件名带版本号 AriaS-<version>-unsigned.ipa
  APP_VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${STAGE_DIR}/Payload/LilaSGal.app/Info.plist" 2>/dev/null || grep -m1 'MARKETING_VERSION' "${IOS_DIR}/project.yml" | sed -E 's/.*"([^"]+)".*/\1/')"
  IPA_PATH="${OUT_DIR}/AriaS-${APP_VERSION:-0.0.0}-unsigned.ipa"
  rm -f "${IPA_PATH}" "${IPA_PATH}.sha256"
  (cd "${STAGE_DIR}" && zip -qry "${IPA_PATH}" Payload)
  shasum -a 256 "${IPA_PATH}" | tee "${IPA_PATH}.sha256"
  echo "SUCCESS: ${IPA_PATH}"

elif [[ "${MODE}" == "simulator" ]]; then
  SIM_ARCH="${LILAS_SIM_ARCH:-$(uname -m)}"
  echo "[3/4] Compiling iOS Simulator Debug .app (arch=${SIM_ARCH})..."
  run_xcodebuild \
    -project "${IOS_DIR}/LilaSGal.xcodeproj" \
    -scheme LilaSGal \
    -configuration Debug \
    -sdk iphonesimulator \
    -destination "generic/platform=iOS Simulator" \
    -derivedDataPath "${BUILD_DIR}/DerivedData" \
    ARCHS="${SIM_ARCH}" \
    ONLY_ACTIVE_ARCH=YES \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    build

  APP_PATH="${BUILD_DIR}/DerivedData/Build/Products/Debug-iphonesimulator/LilaSGal.app"
  if [[ ! -d "${APP_PATH}" ]]; then
    echo "Expected simulator app bundle not found at ${APP_PATH}" >&2
    exit 1
  fi

  SIM_FW_SRC_DIR="${IOS_DIR}/Vendor/SimFrameworks"
  if [[ -d "${SIM_FW_SRC_DIR}" ]]; then
    shopt -s nullglob
    SIM_FW_LIST=("${SIM_FW_SRC_DIR}"/*.framework)
    shopt -u nullglob
    if [[ "${#SIM_FW_LIST[@]}" -gt 0 ]]; then
      rm -rf "${APP_PATH}/Frameworks"
      mkdir -p "${APP_PATH}/Frameworks"
      for fw in "${SIM_FW_LIST[@]}"; do
        fw_name="$(basename "${fw}")"
        echo "  Embedding Simulator ${fw_name} into LilaSGal.app/Frameworks/"
        cp -R "${fw}" "${APP_PATH}/Frameworks/"
        codesign --force --timestamp=none --sign - "${APP_PATH}/Frameworks/${fw_name}"
      done
    fi
  fi
  codesign --force --timestamp=none --sign - "${APP_PATH}"
  echo "[4/4] Simulator bundle ready: ${APP_PATH}"
else
  echo "Unknown mode: ${MODE} (expected: device | simulator)" >&2
  exit 1
fi
