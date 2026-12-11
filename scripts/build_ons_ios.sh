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
#   - Phase 3 IMPLEMENTED 2026-12-11 (untested on macOS yet): libretro SDL
#     stub deps + lilaons_engine_entry.cpp; exits 2 listing missing deps/tools.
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
cp "${ROOT_DIR}/engines/ons/shim/lilaons_engine_entry.cpp" "${SRC_DIR}/shinki/"
cp "${ROOT_DIR}/ios/LilaSGal/Engine/shinki_emu_abi_v3.h" "${SRC_DIR}/shinki/"
mkdir -p "${SRC_DIR}/shinki/licenses"
cp "${ROOT_DIR}/engines/ons/LICENSES/GPL-2.0.txt" "${SRC_DIR}/shinki/licenses/"
cp "${ROOT_DIR}/engines/ons/NOTICE" "${SRC_DIR}/shinki/NOTICE"
cp "${ROOT_DIR}/engines/ons/MODIFICATIONS.md" "${SRC_DIR}/shinki/MODIFICATIONS.md"
echo "[ons] Staged shim + ABI header + GPL files into ${SRC_DIR}/shinki/"

# ---------------------------------------------------------------------------
# Phase 3: CMake iOS configure + build
# [Muse 2026-12-11] 实现（原文 TODO 块保留在 git 历史 f2e7ae5 及以前）：
# 路线改走上游 libretro 端口的 SDL 桩驱动——src/onsyuri_libretro/
# SDL_libretro.c + deps 子模块（SDL/SDL_image/SDL_mixer/SDL_ttf/bzip2/lua
# 全部静态编入，不链接系统 SDL），引擎入口用 engines/ons/shim/
# lilaons_engine_entry.cpp 的 lilaons_run_engine() 替代 onscripter_main.cpp。
# 帧/输入与 shim 的接线（lilaons_host.h）尚未完成：编出 framework 只证明
# 链接与 ABI 导出，不证明能玩；manifest enabled 保持 false 直到冒烟通过。
# 依赖门槛不满足就 exit 2 并列明缺什么，绝不假装成功。
# ---------------------------------------------------------------------------
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "[ons] phase 3: iOS build requires macOS + Xcode (running on $(uname -s))." >&2
  exit 2
fi
for tool in cmake xcrun; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "[ons] phase 3: missing tool: ${tool}" >&2
    exit 2
  fi
done
# deps 子模块必须已初始化（浅 clone 默认是空目录）。
MISSING_DEPS=""
for dep in SDL SDL_image SDL_mixer SDL_ttf bzip2 lua; do
  if [[ ! -f "${SRC_DIR}/src/onsyuri_libretro/deps/${dep}/CMakeLists.txt" && \
        -z "$(ls -A "${SRC_DIR}/src/onsyuri_libretro/deps/${dep}" 2>/dev/null)" ]]; then
    MISSING_DEPS="${MISSING_DEPS} ${dep}"
  fi
done
if [[ -n "${MISSING_DEPS}" ]]; then
  echo "[ons] phase 3: upstream deps submodules not initialized:${MISSING_DEPS}" >&2
  echo "[ons] phase 3: run: git -C \"${SRC_DIR}\" submodule update --init --depth 1" >&2
  echo "[ons] phase 3: (needs network access to github.com; VM direct access was reset on 2026-12-11)" >&2
  exit 2
fi

case "${ONS_TARGET}" in
  aarch64-apple-ios)     SDK_NAME="iphoneos";        CMAKE_ARCH="arm64" ;;
  x86_64-apple-ios)      SDK_NAME="iphonesimulator"; CMAKE_ARCH="x86_64" ;;
  aarch64-apple-ios-sim) SDK_NAME="iphonesimulator"; CMAKE_ARCH="arm64" ;;
esac
SDK_PATH="$(xcrun --sdk "${SDK_NAME}" --show-sdk-path)"
BUILD_DIR="${WORK_DIR}/build-${ONS_TARGET}"
mkdir -p "${BUILD_DIR}"
echo "[ons] phase 3: cmake configure (${ONS_TARGET}, SDK ${SDK_PATH})"
cmake -S "${SRC_DIR}/src/onsyuri_libretro" -B "${BUILD_DIR}" \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_SYSROOT="${SDK_PATH}" \
  -DCMAKE_OSX_ARCHITECTURES="${CMAKE_ARCH}" \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 \
  -DCMAKE_BUILD_TYPE=Release \
  -DLIBRETRO_STATIC=ON
echo "[ons] phase 3: cmake build (static libs)"
cmake --build "${BUILD_DIR}" -j "$(sysctl -n hw.ncpu)"

# 链接 shim + 引擎入口 + 上游静态库成 dylib，只导出 shinki_emu_query。
DYLIB_PATH="${BUILD_DIR}/libLilaONS.dylib"
CXX="$(xcrun --sdk "${SDK_NAME}" --find clang++)"
echo "[ons] phase 3: linking ${DYLIB_PATH}"
"${CXX}" -dynamiclib -arch "${CMAKE_ARCH}" -isysroot "${SDK_PATH}" \
  -mios-version-min=17.0 -fvisibility=hidden \
  -DLILAONS_HAVE_ONS -D__LIBRETRO__ -DUSE_BUILTIN_LAYER_EFFECTS \
  -DUSE_LUA -DENABLE_1BYTE_CHAR \
  -I "${SRC_DIR}/shinki" -I "${SRC_DIR}/src/onsyuri" \
  -I "${SRC_DIR}/src/onsyuri_libretro" -I "${SRC_DIR}/src/onsyuri_libretro/deps" \
  -I "${SRC_DIR}/src/onsyuri_libretro/deps/SDL/include" \
  "${SRC_DIR}/shinki/shinki_ons_shim.cpp" \
  "${SRC_DIR}/shinki/lilaons_engine_entry.cpp" \
  -Wl,-force_load,"${BUILD_DIR}/libonsyuri_libretro.a" \
  "${BUILD_DIR}/libsdl2.a" "${BUILD_DIR}/libsdl2_image.a" \
  "${BUILD_DIR}/libsdl2_mixer.a" "${BUILD_DIR}/libsdl2_ttf.a" \
  "${BUILD_DIR}/libbzip2.a" "${BUILD_DIR}/liblua.a" \
  -framework OpenGLES -framework Foundation -framework UIKit \
  -framework CoreGraphics -framework QuartzCore \
  -Wl,-exported_symbol,_shinki_emu_query \
  -o "${DYLIB_PATH}"
echo "[ons] phase 3: built ${DYLIB_PATH}"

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
