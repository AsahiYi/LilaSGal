#!/usr/bin/env bash
# [Muse 2026-12-11] ONS (ONScripter) iOS build — REWRITTEN from the DSH 2026-12-10 skeleton.
# 原文骨架只打印待办并 exit 2；本次改写保留“未实现就 exit 2”的约定，补上真实步骤。
#
# Contract (docs/ONS-PLAN.md §1):
#   - produces LilaONS.framework exporting shinki_emu_query (Shinki ABI v3)
#   - GPL-2.0-or-later: standalone framework, source published, notices shipped
#   - never linked into the app binary or any other engine
#   - manifest ons.enabled stays false until a real artifact exists
#
# Status 2026-12-11 (honest):
#   - Phase 0-2 REAL: target parsing, manifest read, source checkout/copy, shim staging.
#   - Phase 3 TODO: CMake iOS configure + build. Upstream has NO iOS target
#     (config_platform covers Linux/Windows/Emscripten/Android/Darwin-macOS
#     only) and NO SDL stub yet. The script stops here with exit 2.
#   - Phase 4 REAL (code, unreachable until phase 3 lands): framework
#     packaging (krkr2-style), no-SDL-symbols check, nm shinki_emu_query
#     check, tar.gz + sha256 into out/engines/.
#   - iOS build requires macOS + Xcode; on Linux the script exits 2 at phase 3.
#
# Usage:
#   ./scripts/build_ons_ios.sh                        # default: aarch64-apple-ios (device)
#   ./scripts/build_ons_ios.sh x86_64-apple-ios       # Intel macOS iOS Simulator
#   ./scripts/build_ons_ios.sh aarch64-apple-ios-sim  # Apple Silicon iOS Simulator
#
# Env overrides:
#   LILAS_ONS_SRC        local upstream/fork checkout (dev-only while manifest
#                        commit is PENDING; a PENDING build must never ship)
#   LILAS_ENGINE_WORK_DIR work dir (default: <repo>/build/engines/ons)
set -euo pipefail

# ---------------------------------------------------------------------------
# Phase 0: target parsing (real, krkr2-style)
# ---------------------------------------------------------------------------
ONS_TARGET="${1:-aarch64-apple-ios}"
case "${ONS_TARGET}" in
  aarch64-apple-ios)
    IS_SIMULATOR=0
    SUPPORTED_PLATFORM="iPhoneOS"
    SIM_ARCHIVE_NAME=""
    ;;
  x86_64-apple-ios)
    IS_SIMULATOR=1
    SUPPORTED_PLATFORM="iPhoneSimulator"
    SIM_ARCHIVE_NAME="LilaONS-ios-sim-x86_64.tar.gz"
    ;;
  aarch64-apple-ios-sim)
    IS_SIMULATOR=1
    SUPPORTED_PLATFORM="iPhoneSimulator"
    SIM_ARCHIVE_NAME="LilaONS-ios-sim-arm64.tar.gz"
    ;;
  *)
    echo "[ons] Unsupported target: ${ONS_TARGET} (expected: aarch64-apple-ios | x86_64-apple-ios | aarch64-apple-ios-sim)" >&2
    exit 1
    ;;
esac

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="${ROOT_DIR}/engines/manifest.json"
WORK_DIR="${LILAS_ENGINE_WORK_DIR:-${ROOT_DIR}/build/engines/ons}"
SRC_DIR="${LILAS_ONS_SRC:-${WORK_DIR}/src}"
OUT_ENGINES_DIR="${ROOT_DIR}/out/engines"
if [[ "${IS_SIMULATOR}" -eq 1 ]]; then
  VENDOR_FW_DIR="${ROOT_DIR}/ios/Vendor/SimFrameworks"
else
  VENDOR_FW_DIR="${ROOT_DIR}/ios/Vendor/Frameworks"
fi

mkdir -p "${WORK_DIR}" "${OUT_ENGINES_DIR}" "${VENDOR_FW_DIR}"

# ---------------------------------------------------------------------------
# Phase 1: read the pinned manifest entry (real)
# ---------------------------------------------------------------------------
read -r REPO COMMIT UPSTREAM_REPO UPSTREAM_COMMIT ASSET_NAME ENABLED < <(python3 -c '
import json, sys
m = json.load(open(sys.argv[1], encoding="utf-8"))
e = next(x for x in m["engines"] if x["id"] == "ons")
print(e["repo"], e["commit"], e.get("upstream_repo", ""),
      e.get("upstream_commit", ""), e["asset_name"], str(e["enabled"]).lower())
' "${MANIFEST}")

if [[ -n "${SIM_ARCHIVE_NAME}" ]]; then
  ASSET_NAME="${SIM_ARCHIVE_NAME}"
fi

echo "[ons] Target:    ${ONS_TARGET} (${SUPPORTED_PLATFORM})"
echo "[ons] Fork:      ${REPO} @ ${COMMIT}"
echo "[ons] Upstream:  ${UPSTREAM_REPO} @ ${UPSTREAM_COMMIT}"
echo "[ons] Asset:     ${ASSET_NAME} (enabled=${ENABLED})"

if [[ "${ENABLED}" != "false" ]]; then
  echo "[ons] REFUSAL: manifest ons.enabled is not false; this script only builds while the engine is disabled (see docs/ONS-PLAN.md §1)." >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# Phase 2: source checkout (real) — fork first, local override while PENDING
# ---------------------------------------------------------------------------
if [[ "${COMMIT}" == "PENDING" ]]; then
  # [Muse 2026-12-11] 保守选择：fork 未建、commit 未 pin 时不编造来源。
  # 只允许显式传入的本地上游检出做开发验证，且产物不得发包。
  echo "[ons] WARNING: manifest ons.commit is PENDING (fork Project-Shinkirou/LilaONS not created yet)." >&2
  echo "[ons] WARNING: dev-only build from a local upstream checkout; the artifact must NOT ship." >&2
  if [[ -z "${LILAS_ONS_SRC:-}" ]]; then
    echo "[ons] No source tree: set LILAS_ONS_SRC to a local Onscripter-Yuri checkout, or create the fork first (docs/ONS-PLAN.md step 1)." >&2
    exit 2
  fi
else
  if [[ ! -d "${SRC_DIR}/.git" ]]; then
    echo "[ons] Cloning LilaONS fork..."
    git clone --no-checkout "${REPO}" "${SRC_DIR}"
  fi
  (
    cd "${SRC_DIR}"
    git cat-file -e "${COMMIT}^{commit}" 2>/dev/null || git fetch --depth 1 origin "${COMMIT}" || git fetch origin "${COMMIT}"
    git checkout --force "${COMMIT}"
    git clean -fd
  )
fi

# The source tree must look like Onscripter-Yuri (checked 2026-12-11):
# single root CMakeLists.txt, src/onsyuri/ONScripter.cpp, renderer/gles_renderer.cpp.
if [[ ! -f "${SRC_DIR}/CMakeLists.txt" || ! -f "${SRC_DIR}/src/onsyuri/ONScripter.cpp" ]]; then
  echo "[ons] Source tree at ${SRC_DIR} is not an Onscripter-Yuri checkout (missing CMakeLists.txt or src/onsyuri/ONScripter.cpp)." >&2
  exit 2
fi
echo "[ons] Source tree OK: ${SRC_DIR}"

# Stage the shim + ABI header + GPL files into the source tree (real).
# The fork's CMakeLists.txt (patched in phase 3) compiles shinki/ as the
# framework target; the shim itself never lives in the host repo's build.
mkdir -p "${SRC_DIR}/shinki"
cp "${ROOT_DIR}/engines/ons/shim/shinki_ons_shim.h" "${SRC_DIR}/shinki/"
cp "${ROOT_DIR}/engines/ons/shim/shinki_ons_shim.cpp" "${SRC_DIR}/shinki/"
cp "${ROOT_DIR}/engines/ons/shim/lilaons_host.h" "${SRC_DIR}/shinki/"
cp "${ROOT_DIR}/ios/LilaSGal/Engine/shinki_emu_abi_v3.h" "${SRC_DIR}/shinki/"
mkdir -p "${SRC_DIR}/shinki/licenses"
cp "${ROOT_DIR}/engines/ons/LICENSES/GPL-2.0.txt" "${SRC_DIR}/shinki/licenses/"
cp "${ROOT_DIR}/engines/ons/NOTICE" "${SRC_DIR}/shinki/NOTICE"
cp "${ROOT_DIR}/engines/ons/MODIFICATIONS.md" "${SRC_DIR}/shinki/MODIFICATIONS.md"
echo "[ons] Staged shim + ABI header + GPL files into ${SRC_DIR}/shinki/"

# ---------------------------------------------------------------------------
# Phase 3: CMake iOS configure + build — TODO, exit 2 (do NOT fake success)
# ---------------------------------------------------------------------------
# What is missing (docs/ONS-PLAN.md §7, engines/ons/MODIFICATIONS.md):
#   1. A config_ios() function in the fork's CMakeLists.txt (upstream has
#      config_linux/windows/web/android/darwin only; Darwin is macOS desktop).
#      It must build ONSYURI_CODE minus onscripter_main.cpp (replaced by the
#      lilaons_run_engine() library entry) as a shared library for
#      iphoneos/iphonesimulator, -fvisibility=hidden except shinki_emu_query.
#   2. The SDL stub (step 2): a minimal SDL2/SDL_ttf/SDL_image/SDL_mixer
#      implementation over the lilaons_host.h callbacks + an offscreen GLES
#      FBO, following the upstream libretro precedent
#      (src/onsyuri_libretro/SDL_libretro.c). The exact SDL call inventory
#      comes from the undefined-symbol list at first link time.
#   3. macOS + Xcode (xcrun / iOS SDK). On Linux this phase cannot run.
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "[ons] TODO phase 3: iOS build requires macOS + Xcode (running on $(uname -s))." >&2
  echo "[ons] TODO phase 3: add config_ios() to the fork CMakeLists.txt and implement the SDL stub (see above)." >&2
  exit 2
fi
echo "[ons] TODO phase 3: config_ios() + SDL stub are not implemented yet (see script header)." >&2
echo "[ons] TODO phase 3: implement them in the fork, then re-run this script." >&2
exit 2

# ---------------------------------------------------------------------------
# Phase 4: framework packaging + verification — REAL code, reachable once
# phase 3 produces ${DYLIB_PATH}. (Krkr2-style; kept live, not commented
# out, so phase 3 only has to set DYLIB_PATH and delete the exit 2 above.)
# ---------------------------------------------------------------------------
# DYLIB_PATH is set by phase 3 to the built shared library
# (e.g. ${WORK_DIR}/build-ios/libLilaONS.dylib).
FW_DIR="${VENDOR_FW_DIR}/LilaONS.framework"
rm -rf "${FW_DIR}"
mkdir -p "${FW_DIR}"

cp "${DYLIB_PATH}" "${FW_DIR}/LilaONS"
chmod 0755 "${FW_DIR}/LilaONS"

# LC_ID_DYLIB must be @rpath/LilaONS.framework/LilaONS (krkr2 same rule).
xcrun install_name_tool -id "@rpath/LilaONS.framework/LilaONS" "${FW_DIR}/LilaONS"

# GPL notices ship INSIDE the framework bundle.
cp "${SRC_DIR}/shinki/licenses/GPL-2.0.txt" "${FW_DIR}/LICENSE-GPL-2.0.txt"
cp "${SRC_DIR}/shinki/NOTICE" "${FW_DIR}/NOTICE"
cp "${SRC_DIR}/shinki/MODIFICATIONS.md" "${FW_DIR}/MODIFICATIONS.md"

# [Muse 2026-12-11] M6 版本核对：本模板的 MinimumOSVersion 原文是 16.0，App 的部署目标是 iOS 17.0
# （ios/project.yml 全局与 target 两处 deploymentTarget 均为 "17.0"），framework 随 App 打包、
# App 本身装不到 iOS 16 上，所以 16.0 的下限实际永远够不着，统一改成 17.0；CFBundleShortVersionString
# 的 0.1.0 是 ONS framework 自身的版本，有意不与 App 版本（0.2.2）同步——App 版本唯一来源是
# ios/project.yml 的 MARKETING_VERSION / CURRENT_PROJECT_VERSION，经 $(...) 进 Info.plist。
cat > "${FW_DIR}/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>LilaONS</string>
    <key>CFBundleIdentifier</key>
    <string>com.lilasgal.engine.lilaons</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>LilaONS</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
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

echo "[ons] Verifying packaged framework..."
OTOOL_OUT="$(xcrun otool -D "${FW_DIR}/LilaONS")"
echo "${OTOOL_OUT}"
grep -Fq "@rpath/LilaONS.framework/LilaONS" <<< "${OTOOL_OUT}"
NM_OUT="$(xcrun nm -gUj "${FW_DIR}/LilaONS")"
grep -Fqx "_shinki_emu_query" <<< "${NM_OUT}"
# No-SDL-symbols check (step 2 acceptance: "能编出 .a，无 SDL 符号").
# Any undefined SDL_* symbol means the stub is incomplete and the framework
# would fail to load on iOS (no SDL2 framework is shipped).
# (nm -gUj prints one bare symbol per line, e.g. _SDL_Init.)
if grep -q "^_SDL_" <<< "${NM_OUT}"; then
  echo "[ons] FAIL: framework still references SDL symbols (stub incomplete):" >&2
  grep "^_SDL_" <<< "${NM_OUT}" | head -20 >&2
  exit 1
fi
plutil -lint "${FW_DIR}/Info.plist"

ARCHIVE_PATH="${OUT_ENGINES_DIR}/${ASSET_NAME}"
rm -f "${ARCHIVE_PATH}" "${ARCHIVE_PATH}.sha256"
tar -C "${VENDOR_FW_DIR}" -czf "${ARCHIVE_PATH}" LilaONS.framework
shasum -a 256 "${ARCHIVE_PATH}" | tee "${ARCHIVE_PATH}.sha256"
ls -lh "${ARCHIVE_PATH}"
echo "[ons] SUCCESS: ${ARCHIVE_PATH}"
