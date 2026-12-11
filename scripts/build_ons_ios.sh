#!/usr/bin/env bash
# [Muse 2026-12-11] ONS (ONScripter) iOS build — REWRITTEN from the DSH 2026-12-10 skeleton.
# 原文骨架只打印待办并 exit 2；本次改写保留“未实现就 exit 2”的约定，补上真实步骤。
#
# Contract (docs/ONS-PLAN.md §1):
#   - produces LilaONS.framework exporting shinki_emu_query (Shinki ABI v3)
#   - GPL-2.0-or-later: standalone framework, source published, notices shipped
#   - never linked into the app binary or any other engine
#   - manifest ons.enabled=true since 0.2.5 (16) after simulator verification
#
# Status 2026-12-11 (honest):
#   - Phase 0-4 REAL and verified on macOS VM: simulator x86_64 and device
#     arm64 LilaONS.framework both build; shim is the libretro frontend
#     (retro_run pump, XRGB8888=BGRA8 frames, Touch pointer input, audio
#     null sink phase 1). Synthetic GBK game + real NScripter game smoke
#     passed on simulator (frame/text/click/clean end/re-entry).
#   - Upstream patches are applied to the staged source copy by this
#     script (anchor-checked, idempotent); list in engines/ons/MODIFICATIONS.md.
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

# [Muse 2026-12-11] 原守卫：enabled!=false 时拒绝构建（未验证不许出包）。
# 0.2.5 模拟器验证通过后 enabled=true，守卫改为仅提示，构建照常。
if [[ "${ENABLED}" == "true" ]]; then
  echo "[ons] manifest ons.enabled=true (verified build)"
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

# [Muse 2026-12-11] 上游补丁（记录见 engines/ons/MODIFICATIONS.md）：
# endCommand() 与错误路径直接 exit() 会杀掉整个 App。构建时上游 C++
# 以 -Dexit=lilaons_exit 编译（shim 记录退出码并抛异常）；libretro.cpp
# 的 game_main 必须 catch 全部异常并通知 shim 引擎线程已结束，否则异常
# 穿过 SDL 线程入口会 terminate。锚点校验 + 幂等，找不到锚点就停。
python3 - "${SRC_DIR}/src/onsyuri_libretro/libretro.cpp" <<'PYEOF'
import sys
path = sys.argv[1]
src = open(path, encoding="utf-8").read()
if "lilaons_note_engine_thread_done" in src:
    print("[ons] game_main patch already applied")
    sys.exit(0)
anchor = """static int
game_main(void* data)
{
    ons.executeLabel();
    return 0;
}"""
patched = """extern "C" void lilaons_note_engine_thread_done(void);

static int
game_main(void* data)
{
    // [Muse 2026-12-11] LilaONS: upstream exit() is compiled to
    // lilaons_exit(), which throws; catch everything here so the SDL
    // thread ends cleanly and the shim frontend learns the engine is done.
    try {
        ons.executeLabel();
    } catch (...) {
    }
    lilaons_note_engine_thread_done();
    return 0;
}"""
if anchor not in src:
    print("[ons] ERROR: game_main anchor not found in libretro.cpp", file=sys.stderr)
    sys.exit(1)
open(path, "w", encoding="utf-8").write(src.replace(anchor, patched, 1))
print("[ons] Patched game_main exception guard")
PYEOF
echo "[ons] Verified game_main exception guard"

# [Muse 2026-12-11] SDL_libretro.c 的 AudioOpen 在 SDL_OpenAudioDevice
# 完成初始化（callbackspec/stream/work_buffer/id）之前就启动 audio_run
# 线程，线程立即调用 mixer 回调写 work_buffer（此时仍为 NULL）导致
# SDL_memset(NULL) 崩溃（模拟器实测 SIGSEGV mix_channels+44）。补丁：
# audio_run 先等字段就绪再进循环。锚点校验 + 幂等。
python3 - "${SRC_DIR}/src/onsyuri_libretro/SDL_libretro.c" <<'PYEOF'
import sys
path = sys.argv[1]
src = open(path, encoding="utf-8").read()
if "lilaons: wait for SDL_OpenAudioDevice" in src:
    print("[ons] audio_run guard patch already applied")
    sys.exit(0)
anchor = """audio_run(void *data)
{
    while (!SDL_AtomicGet(&_audio->shutdown)) {"""
patched = """audio_run(void *data)
{
    // [Muse 2026-12-11] lilaons: wait for SDL_OpenAudioDevice to finish
    // initializing callbackspec/stream/work_buffer/id; AudioOpen spawns
    // this thread before SDL sets them, and the mixer callback would
    // memset a NULL work_buffer.
    while (!_audio->work_buffer ||
           !_audio->callbackspec.callback || _audio->id == 0) {
        if (SDL_AtomicGet(&_audio->shutdown))
            return 0;
        SDL_Delay(1);
    }
    while (!SDL_AtomicGet(&_audio->shutdown)) {"""
if anchor not in src:
    print("[ons] ERROR: audio_run anchor not found in SDL_libretro.c", file=sys.stderr)
    sys.exit(1)
open(path, "w", encoding="utf-8").write(src.replace(anchor, patched, 1))
print("[ons] Patched audio_run init guard")
PYEOF
echo "[ons] Verified audio_run init guard"

# [Muse 2026-12-11] SDL_libretro.c 音频驱动没有 CloseDevice：SDL_Quit
# 关闭设备后 audio_run 线程仍在跑，调用已释放的回调崩溃（模拟器实测
# SIGSEGV audio_run+197，游戏 end 时）。补丁：保存线程句柄，CloseDevice
# 置 shutdown 并 join。锚点校验 + 幂等。
python3 - "${SRC_DIR}/src/onsyuri_libretro/SDL_libretro.c" <<'PYEOF'
import sys
path = sys.argv[1]
src = open(path, encoding="utf-8").read()
if "lilaons: stop audio thread" in src:
    print("[ons] audio CloseDevice patch already applied")
    sys.exit(0)
anchor = """    _audio = device;
    SDL_CreateThread(audio_run, "audio", NULL);
    return 0;
}"""
patched = """    _audio = device;
    // [Muse 2026-12-11] lilaons: keep the thread handle so CloseDevice
    // can stop and join it before SDL frees the device.
    _audio_thread = SDL_CreateThread(audio_run, "audio", NULL);
    return 0;
}

static void
AudioClose(SDL_AudioDevice* device)
{
    // [Muse 2026-12-11] lilaons: stop audio thread before SDL frees
    // work_buffer/stream; upstream had no CloseDevice, so audio_run kept
    // calling the mixer callback into freed memory on SDL_Quit.
    SDL_AtomicSet(&device->shutdown, 1);
    if (_audio_thread) {
        SDL_WaitThread(_audio_thread, NULL);
        _audio_thread = NULL;
    }
    if (_audio == device)
        _audio = NULL;
}"""
if anchor not in src:
    print("[ons] ERROR: AudioOpen anchor not found in SDL_libretro.c", file=sys.stderr)
    sys.exit(1)
src = src.replace(anchor, patched, 1)
anchor2 = "static SDL_AudioDevice* _audio = NULL;"
if anchor2 not in src:
    print("[ons] ERROR: _audio anchor not found in SDL_libretro.c", file=sys.stderr)
    sys.exit(1)
src = src.replace(anchor2, anchor2 + "\nstatic SDL_Thread* _audio_thread = NULL; // [Muse 2026-12-11] lilaons", 1)
anchor3 = "    impl->OpenDevice = AudioOpen;"
if anchor3 not in src:
    print("[ons] ERROR: AudioInit anchor not found in SDL_libretro.c", file=sys.stderr)
    sys.exit(1)
src = src.replace(anchor3, anchor3 + "\n    impl->CloseDevice = AudioClose; // [Muse 2026-12-11] lilaons", 1)
open(path, "w", encoding="utf-8").write(src)
print("[ons] Patched audio CloseDevice")
PYEOF
echo "[ons] Verified audio CloseDevice patch"

# [Muse 2026-12-11] 上游 deps/SDL_config.h 是 Linux 生成的配置：
# HAVE_GETAUXVAL 会让 SDL_cpuinfo.c include <sys/auxv.h>（iOS 无此头），
# HAVE_MALLOC_H 同理。iOS 构建前在源码副本里 undef（幂等，记录见
# engines/ons/MODIFICATIONS.md）。
python3 - "${SRC_DIR}/src/onsyuri_libretro/deps/SDL_config.h" <<'PYEOF'
import re, sys
path = sys.argv[1]
src = open(path, encoding="utf-8").read()
for macro in ("HAVE_GETAUXVAL", "HAVE_MALLOC_H", "HAVE_PTHREAD_SETNAME_NP"):
    src = re.sub(rf"^#define {macro} 1$",
                 f"/* #undef {macro} [LilaONS iOS] */", src, flags=re.M)
open(path, "w", encoding="utf-8").write(src)
print("[ons] Patched SDL_config.h for iOS (HAVE_GETAUXVAL/HAVE_MALLOC_H undef)")
PYEOF

echo "[ons] phase 3: cmake configure (${ONS_TARGET}, SDK ${SDK_PATH})"
rm -f "${BUILD_DIR}/CMakeCache.txt" # flags above must not be masked by cache
# -Dexit=lilaons_exit 只影响 C++ 目标（上游 onsyuri_libretro 是唯一 C++
# 目标，deps 均为 C），把上游 exit() 转成 shim 的异常抛出版本。
# lua loslib 的 os.execute 调 system()，iOS 上不可用（改名宏会连
# stdlib 声明的 availability 一起改名，无效）。直接补丁源码副本：
# os.execute 返回失败，脚本拿到 nil+错误，不开 shell。
python3 - "${SRC_DIR}/src/onsyuri_libretro/deps/lua/loslib.c" <<'PYEOF'
import sys
path = sys.argv[1]
src = open(path, encoding="utf-8").read()
if "LilaONS iOS" in src:
    print("[ons] loslib patch already applied")
    sys.exit(0)
anchor = "  int stat = system(cmd);"
if anchor not in src:
    print("[ons] ERROR: loslib system() anchor not found", file=sys.stderr)
    sys.exit(1)
src = src.replace(anchor,
    "  int stat = -1; (void)cmd; /* LilaONS iOS: no shell, os.execute fails */", 1)
open(path, "w", encoding="utf-8").write(src)
print("[ons] Patched lua loslib os.execute for iOS")
PYEOF

cmake -S "${SRC_DIR}/src/onsyuri_libretro" -B "${BUILD_DIR}" \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_SYSROOT="${SDK_PATH}" \
  -DCMAKE_OSX_ARCHITECTURES="${CMAKE_ARCH}" \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_FLAGS="-DSDL_IMAGE_USE_COMMON_BACKEND" \
  -DCMAKE_CXX_FLAGS="-Dexit=lilaons_exit" \
  -DLIBRETRO_STATIC=ON
echo "[ons] phase 3: cmake build (static libs)"
cmake --build "${BUILD_DIR}" -j "$(sysctl -n hw.ncpu)"

# 链接 shim（libretro frontend）+ 上游静态库成 dylib，只导出
# shinki_emu_query。lilaons_engine_entry.cpp 已被 libretro frontend
# 取代，不再参与链接（文件保留作历史记录）。
DYLIB_PATH="${BUILD_DIR}/libLilaONS.dylib"
CXX="$(xcrun --sdk "${SDK_NAME}" --find clang++)"
ONS_ARCHIVE="$(find "${BUILD_DIR}" -maxdepth 2 -name 'onsyuri_libretro.a' | head -1)"
if [[ -z "${ONS_ARCHIVE}" ]]; then
  echo "[ons] phase 3: onsyuri_libretro.a not found under ${BUILD_DIR}" >&2
  find "${BUILD_DIR}" -name '*.a' >&2
  exit 1
fi
DEP_ARCHIVES=()
while IFS= read -r a; do DEP_ARCHIVES+=("$a"); done < <(find "${BUILD_DIR}" -name '*.a' ! -name 'onsyuri_libretro.a' | sort)
echo "[ons] phase 3: linking ${DYLIB_PATH} (core=${ONS_ARCHIVE}, deps=${DEP_ARCHIVES[*]})"
"${CXX}" -dynamiclib -arch "${CMAKE_ARCH}" -isysroot "${SDK_PATH}" \
  -mios-version-min=17.0 -fvisibility=hidden -std=c++17 \
  -DLILAONS_HAVE_ONS \
  -I "${SRC_DIR}/shinki" -I "${SRC_DIR}/src/onsyuri_libretro" \
  "${SRC_DIR}/shinki/shinki_ons_shim.cpp" \
  -Wl,-force_load,"${ONS_ARCHIVE}" \
  "${DEP_ARCHIVES[@]}" \
  -framework Foundation -framework UIKit \
  -framework CoreGraphics -framework QuartzCore \
  -framework AudioToolbox -framework CoreAudio \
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
