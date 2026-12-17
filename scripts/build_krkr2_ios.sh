#!/usr/bin/env bash
set -euo pipefail

# Build compliant BSD/MIT KiriKiri2 (`krkr2.framework`) for iOS device or simulator from pinned
# `engines/manifest.json` entry (Project-Shinkirou/krkr2, zero GPL, zero FMOD).
#
# Usage:
#   ./scripts/build_krkr2_ios.sh                        # default: aarch64-apple-ios (device)
#   ./scripts/build_krkr2_ios.sh x86_64-apple-ios       # Intel macOS iOS Simulator
#   ./scripts/build_krkr2_ios.sh aarch64-apple-ios-sim  # Apple Silicon iOS Simulator
#
# Output:
#   - Device:    ios/Vendor/Frameworks/krkr2.framework/ & out/engines/krkr2-ios-arm64.tar.gz
#   - Simulator: ios/Vendor/SimFrameworks/krkr2.framework/ & out/engines/krkr2-ios-sim-<arch>.tar.gz

KRKR2_TARGET="${1:-aarch64-apple-ios}"
case "${KRKR2_TARGET}" in
  aarch64-apple-ios)
    IS_SIMULATOR=0
    SUPPORTED_PLATFORM="iPhoneOS"
    SIM_ARCHIVE_NAME=""
    ;;
  x86_64-apple-ios)
    IS_SIMULATOR=1
    SUPPORTED_PLATFORM="iPhoneSimulator"
    SIM_ARCHIVE_NAME="krkr2-ios-sim-x86_64.tar.gz"
    ;;
  aarch64-apple-ios-sim)
    IS_SIMULATOR=1
    SUPPORTED_PLATFORM="iPhoneSimulator"
    SIM_ARCHIVE_NAME="krkr2-ios-sim-arm64.tar.gz"
    ;;
  *)
    echo "Unsupported KRKR2_TARGET: ${KRKR2_TARGET} (expected: aarch64-apple-ios | x86_64-apple-ios | aarch64-apple-ios-sim)" >&2
    exit 1
    ;;
esac

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="${ROOT_DIR}/engines/manifest.json"
WORK_DIR="${LILAS_ENGINE_WORK_DIR:-${ROOT_DIR}/build/engines/krkr2}"
SRC_DIR="${WORK_DIR}/src"
UPSTREAM_SRC_DIR="${WORK_DIR}/upstream_src"
REPORT_DIR="${WORK_DIR}/report-${KRKR2_TARGET}"
OUT_ENGINES_DIR="${ROOT_DIR}/out/engines"
if [[ "${IS_SIMULATOR}" -eq 1 ]]; then
  VENDOR_FW_DIR="${ROOT_DIR}/ios/Vendor/SimFrameworks"
else
  VENDOR_FW_DIR="${ROOT_DIR}/ios/Vendor/Frameworks"
fi

mkdir -p "${WORK_DIR}" "${OUT_ENGINES_DIR}" "${VENDOR_FW_DIR}"

# [Muse 2026-12-11] 构建前磁盘余量检查：krkr2 全量构建（含 vcpkg）占磁盘大，余量不足会在中途失败且难清理。
# macOS df -k 第 2 行第 4 列为可用 1024-byte 块数；20GB = 20971520 KB。余量 <20GB 拒绝并提示清理。
DF_AVAIL_KB="$(df -k "${WORK_DIR}" | awk 'NR==2 {print $4}')"
if [[ "${DF_AVAIL_KB}" =~ ^[0-9]+$ ]]; then
  if [[ "${DF_AVAIL_KB}" -lt 20971520 ]]; then
    echo "::error::[krkr2] 磁盘余量不足：${WORK_DIR} 仅剩 $((DF_AVAIL_KB / 1024))MB 可用，需 >=20GB。请清理后重试（例如删除旧的 ${ROOT_DIR}/build/engines/krkr2 或 Xcode DerivedData）。" >&2
    exit 1
  fi
  echo "[krkr2] 磁盘余量检查通过：$((DF_AVAIL_KB / 1024 / 1024))GB 可用（${WORK_DIR}）"
else
  echo "[krkr2] 警告：无法解析 df 输出（${DF_AVAIL_KB}），跳过磁盘余量检查" >&2
fi

read -r REPO COMMIT UPSTREAM_REPO UPSTREAM_SYNC_COMMIT ASSET_NAME < <(python3 -c '
import json, sys
m = json.load(open(sys.argv[1], encoding="utf-8"))
e = next(x for x in m["engines"] if x["id"] == "krkr")
print(e["repo"], e["commit"], e["upstream_repo"], e["upstream_sync_commit"], e["asset_name"])
' "${MANIFEST}")

if [[ -n "${SIM_ARCHIVE_NAME}" ]]; then
  ASSET_NAME="${SIM_ARCHIVE_NAME}"
fi

echo "[krkr2] Target:        ${KRKR2_TARGET} (${SUPPORTED_PLATFORM})"
echo "[krkr2] Repo:          ${REPO}"
echo "[krkr2] Commit:        ${COMMIT}"
echo "[krkr2] Upstream sync: ${UPSTREAM_REPO} @ ${UPSTREAM_SYNC_COMMIT}"

if [[ ! -d "${SRC_DIR}/.git" ]]; then
  echo "[krkr2] Cloning Shinki KrKr2 repository with submodules..."
  git clone --no-checkout "${REPO}" "${SRC_DIR}"
fi

(
  cd "${SRC_DIR}"
  # [DSH-PATCH-33] offline-safe: only fetch when the pinned commit is missing
git cat-file -e "${COMMIT}^{commit}" 2>/dev/null || git fetch --depth 1 origin "${COMMIT}" || git fetch origin "${COMMIT}"
  git checkout --force "${COMMIT}"
  git clean -fd
  git submodule sync --recursive
  # [DSH-PATCH-34] offline-safe: submodules are usually already checked out; a network
  # failure here must not abort the build.
  git submodule update --init --recursive --depth 1 || git submodule update --init --recursive || \
    echo "[krkr2] WARN: submodule update failed (offline?), continuing with the existing checkout"
)

if [[ ! -d "${UPSTREAM_SRC_DIR}/.git" ]]; then
  echo "[krkr2] Sparse-cloning zero-GPL upstream ${UPSTREAM_REPO}..."
  git clone --depth 1 --filter=blob:none --no-checkout "${UPSTREAM_REPO}" "${UPSTREAM_SRC_DIR}"
fi

(
  cd "${UPSTREAM_SRC_DIR}"
  git sparse-checkout set cpp/plugins cpp/core/kag
  git cat-file -e "${UPSTREAM_SYNC_COMMIT}^{commit}" 2>/dev/null || git fetch --depth 1 origin "${UPSTREAM_SYNC_COMMIT}" || git fetch origin "${UPSTREAM_SYNC_COMMIT}"
  git checkout --force "${UPSTREAM_SYNC_COMMIT}"
)

echo "[krkr2] Syncing zero-GPL upstream 2468785842/krkr2 core fixes & 7 new plugins (v0.1.1)..."
python3 - "${SRC_DIR}" "${UPSTREAM_SRC_DIR}" << 'PY'
import pathlib, shutil, sys

src = pathlib.Path(sys.argv[1])
up = pathlib.Path(sys.argv[2])

# 1. Header-only TVPLog.h compatibility bridge over spdlog (used by synced motionplayer & psbfile)
tvplog_path = src / "cpp/core/log/TVPLog.h"
tvplog_path.parent.mkdir(parents=True, exist_ok=True)
tvplog_path.write_text(r'''// Header-only TVPLog bridge routing 2468785842/krkr2 core_log calls to spdlog.
#ifndef TVPLogH
#define TVPLogH

#include <fmt/format.h>
#include <spdlog/spdlog.h>

#include <memory>
#include <string>
#include <utility>

enum class TVPLogLevel {
    Trace,
    Debug,
    Info,
    Warn,
    Error,
    Fatal,
};

struct ITVPSink {
    virtual void write(TVPLogLevel level, const char *category,
                       const std::string &message) = 0;
    virtual ~ITVPSink() = default;
};

inline void TVPLog(TVPLogLevel level, const char *category,
                   const std::string &message) {
    auto logger = category ? spdlog::get(category) : nullptr;
    if(!logger)
        logger = spdlog::default_logger();
    if(!logger)
        return;
    switch(level) {
        case TVPLogLevel::Trace:
            logger->trace("{}", message);
            break;
        case TVPLogLevel::Debug:
            logger->debug("{}", message);
            break;
        case TVPLogLevel::Info:
            logger->info("{}", message);
            break;
        case TVPLogLevel::Warn:
            logger->warn("{}", message);
            break;
        case TVPLogLevel::Error:
            logger->error("{}", message);
            break;
        case TVPLogLevel::Fatal:
            logger->critical("{}", message);
            break;
    }
}

inline void TVPRegisterLogSink(std::unique_ptr<ITVPSink>) {}
inline void TVPUnregisterAllLogSinks() {}

template <typename... Args>
inline void TVPLogFmt(const TVPLogLevel level, const char *category,
                      fmt::format_string<Args...> fmt_str, Args &&...args) {
    TVPLog(level, category, fmt::format(fmt_str, std::forward<Args>(args)...));
}

class TVPCategoryLogger {
    const char *category_;

    void log(const TVPLogLevel level, const std::string &message) const {
        TVPLog(level, category_, message);
    }

public:
    explicit TVPCategoryLogger(const char *category) : category_(category) {}

    [[nodiscard]] const char *category() const { return category_; }

    void trace(const std::string &message) const { log(TVPLogLevel::Trace, message); }
    void debug(const std::string &message) const { log(TVPLogLevel::Debug, message); }
    void info(const std::string &message) const { log(TVPLogLevel::Info, message); }
    void warn(const std::string &message) const { log(TVPLogLevel::Warn, message); }
    void error(const std::string &message) const { log(TVPLogLevel::Error, message); }
    void critical(const std::string &message) const { log(TVPLogLevel::Fatal, message); }

    template <typename... Args>
    void trace(fmt::format_string<Args...> fmt_str, Args &&...args) const {
        TVPLogFmt(TVPLogLevel::Trace, category_, fmt_str, std::forward<Args>(args)...);
    }
    template <typename... Args>
    void debug(fmt::format_string<Args...> fmt_str, Args &&...args) const {
        TVPLogFmt(TVPLogLevel::Debug, category_, fmt_str, std::forward<Args>(args)...);
    }
    template <typename... Args>
    void info(fmt::format_string<Args...> fmt_str, Args &&...args) const {
        TVPLogFmt(TVPLogLevel::Info, category_, fmt_str, std::forward<Args>(args)...);
    }
    template <typename... Args>
    void warn(fmt::format_string<Args...> fmt_str, Args &&...args) const {
        TVPLogFmt(TVPLogLevel::Warn, category_, fmt_str, std::forward<Args>(args)...);
    }
    template <typename... Args>
    void error(fmt::format_string<Args...> fmt_str, Args &&...args) const {
        TVPLogFmt(TVPLogLevel::Error, category_, fmt_str, std::forward<Args>(args)...);
    }
    template <typename... Args>
    void critical(fmt::format_string<Args...> fmt_str, Args &&...args) const {
        TVPLogFmt(TVPLogLevel::Fatal, category_, fmt_str, std::forward<Args>(args)...);
    }
};

#define TVP_LOG_HANDLE_LEVEL(level)                                            \
    void level(const std::string &message) const { cat().level(message); }     \
    template <typename... Args>                                                \
    void level(fmt::format_string<Args...> fmt_str, Args &&...args) const {    \
        cat().level(fmt_str, std::forward<Args>(args)...);                     \
    }

template <auto Fn>
struct TVPLogHandle {
    TVP_LOG_HANDLE_LEVEL(trace)
    TVP_LOG_HANDLE_LEVEL(debug)
    TVP_LOG_HANDLE_LEVEL(info)
    TVP_LOG_HANDLE_LEVEL(warn)
    TVP_LOG_HANDLE_LEVEL(error)
    TVP_LOG_HANDLE_LEVEL(critical)
private:
    [[nodiscard]] static decltype(auto) cat() { return Fn(); }
};

#undef TVP_LOG_HANDLE_LEVEL

#define TVP_DEFINE_LOG_CATEGORY(CategoryName, category_string)                 \
    inline TVPCategoryLogger(&TVP##CategoryName##Log()) {                      \
        static TVPCategoryLogger logger(category_string);                      \
        return logger;                                                         \
    }                                                                          \
    inline constexpr TVPLogHandle<(&TVP##CategoryName##Log)>                   \
        G_##CategoryName##Log {}

TVP_DEFINE_LOG_CATEGORY(Core, "core");
TVP_DEFINE_LOG_CATEGORY(Tjs2, "tjs2");
TVP_DEFINE_LOG_CATEGORY(Plugin, "plugin");
TVP_DEFINE_LOG_CATEGORY(Engine, "engine");
TVP_DEFINE_LOG_CATEGORY(Exception, "exception");

#endif
''', encoding="utf-8")
print("[krkr2] Installed header-only cpp/core/log/TVPLog.h shim OK.")

# 2. Sync KAGParserEx (adds taglist, ParamMacros, MultiLineTagEnabled — fixes KAGEx silent black screen)
shutil.copy2(up / "cpp/core/kag/KAGParserEx.h", src / "cpp/core/base/KAGParser.h")
kag_cpp = (up / "cpp/core/kag/KAGParserEx.cpp").read_text(encoding="utf-8")
for old_inc, new_inc in [
    ('#include "KAGParserEx.h"', '#include "KAGParser.h"'),
    ('#include "utils/DebugIntf.h"', '#include "DebugIntf.h"'),
]:
    if kag_cpp.count(old_inc) != 1:
        raise SystemExit(f"KAGParserEx.cpp: expected 1 match for {old_inc}, got {kag_cpp.count(old_inc)}")
    kag_cpp = kag_cpp.replace(old_inc, new_inc, 1)
(src / "cpp/core/base/KAGParser.cpp").write_text(kag_cpp, encoding="utf-8")
print("[krkr2] Synced KAGParserEx (taglist + ParamMacros + MultiLineTagEnabled) into cpp/core/base/KAGParser.* OK.")

# 3. Sync motionplayer sources (keeping Shinki's PUBLIC main.cpp CMakeLists layout!)
mp_count = 0
for f in sorted((up / "cpp/plugins/motionplayer").iterdir()):
    if f.is_file() and f.suffix in {".cpp", ".h", ".hpp"}:
        shutil.copy2(f, src / "cpp/plugins/motionplayer" / f.name)
        mp_count += 1
mp_cmake = src / "cpp/plugins/motionplayer/CMakeLists.txt"
mp_txt = mp_cmake.read_text(encoding="utf-8")
mp_anchor = "        RuntimeSupport.cpp\n"
mp_add = (
    "        RuntimeSupport.cpp\n"
    "        BlinkControl.cpp\n"
    "        PhysicsControl.cpp\n"
    "        BezierPatch.cpp\n"
)
if mp_txt.count(mp_anchor) != 1:
    raise SystemExit(f"motionplayer/CMakeLists.txt: expected 1 RuntimeSupport.cpp anchor, got {mp_txt.count(mp_anchor)}")
mp_cmake.write_text(mp_txt.replace(mp_anchor, mp_add, 1), encoding="utf-8")
print(f"[krkr2] Synced {mp_count} motionplayer source files + BlinkControl/PhysicsControl/BezierPatch CMake entries OK.")

# 3b. [DSH-PATCH-motionplayer-varibleKeys] Class-object-safe raw callbacks for
# motionplayer's misspelled `varibleKeys` alias.
# 《魔女的夜宴》 data.xp3>startup.tjs(2) executes
#     Motion.Player.varibleKeys = [];
# on the CLASS object (there is no native instance behind objthis), which the
# plain NCB_PROPERTY_RO registration rejects outright:
#     Invalid operation for Read-only or Write-only property [member=varibleKeys]
# (TJS_E_ACCESSDENYED) -> startup.tjs aborts at line 2 and the game never boots.
# Fix: route the property through RawCallback + tTJSNativeClassMethodCallback.
#   objthis == native instance -> real getter/setter on the instance
#   objthis == class object    -> per-class static tTJSVariant fallback, TJS_S_OK
# so neither TJS_E_ACCESSDENYED nor TJS_E_NATIVECLASSCRASH can escape.
mp_main = src / "cpp/plugins/motionplayer/main.cpp"
mp_src = mp_main.read_text(encoding="utf-8")

mp_helper_anchor = '#include "log/TVPLog.h"\n'
mp_helper_code = r'''
// ------------------------------------------------------------------
// [DSH-PATCH-motionplayer-varibleKeys] class-object-safe raw callbacks for
// the misspelled `varibleKeys` alias (kept spelled as shipped).
// 《魔女的夜宴》 data.xp3>startup.tjs(2) runs
//     Motion.Player.varibleKeys = [];
// on the CLASS object, where objthis has no native instance. The plain
// NCB_PROPERTY_RO registration fails there, so these callbacks fall back to a
// per-class static tTJSVariant and return TJS_S_OK.
// ------------------------------------------------------------------
namespace {

    struct MotionPlayerVaribleKeysStorage {
        static tTJSVariant &ref() {
            static tTJSVariant storage;
            return storage;
        }
    };

    struct MotionEmoteVaribleKeysStorage {
        static tTJSVariant &ref() {
            static tTJSVariant storage;
            return storage;
        }
    };

    struct MotionD3DEmoteVaribleKeysStorage {
        static tTJSVariant &ref() {
            static tTJSVariant storage;
            return storage;
        }
    };

    inline EmotePlayer *motionResolveEmoteInstance(iTJSDispatch2 *objthis) {
        if(!objthis) {
            return nullptr;
        }
        EmotePlayer *inst =
            ncbInstanceAdaptor<EmotePlayer>::GetNativeInstance(objthis, false);
        if(!inst) {
            inst = ncbInstanceAdaptor<D3DEmotePlayer>::GetNativeInstance(objthis,
                                                                         false);
        }
        return inst;
    }

    template <class StorageT>
    tjs_error motionPlayerVaribleKeysGet(tTJSVariant *result, tjs_int numparams,
                                         tTJSVariant **param,
                                         iTJSDispatch2 *objthis) {
        (void)numparams;
        (void)param;
        if(result) {
            result->Clear();
        }
        Player *self =
            objthis ? ncbInstanceAdaptor<Player>::GetNativeInstance(objthis, false)
                    : nullptr;
        if(self) {
            if(result) {
                *result = self->getVariableKeys();
            }
            return TJS_S_OK;
        }
        // Class object (Motion.Player.varibleKeys): static fallback value.
        if(result) {
            *result = StorageT::ref();
        }
        return TJS_S_OK;
    }

    template <class StorageT>
    tjs_error motionPlayerVaribleKeysSet(tTJSVariant *result, tjs_int numparams,
                                         tTJSVariant **param,
                                         iTJSDispatch2 *objthis) {
        if(result) {
            result->Clear();
        }
        const tTJSVariant *incoming =
            (numparams > 0 && param && param[0]) ? param[0] : nullptr;
        Player *self =
            objthis ? ncbInstanceAdaptor<Player>::GetNativeInstance(objthis, false)
                    : nullptr;
        if(self) {
            if(incoming) {
                self->setVariableKeys(*incoming);
            }
            return TJS_S_OK;
        }
        // Class object assignment (Motion.Player.varibleKeys = [...]): never
        // throw, just keep the value in the per-class static fallback.
        if(incoming) {
            StorageT::ref() = *incoming;
        } else {
            StorageT::ref().Clear();
        }
        return TJS_S_OK;
    }

    template <class StorageT>
    tjs_error motionEmoteVaribleKeysGet(tTJSVariant *result, tjs_int numparams,
                                        tTJSVariant **param,
                                        iTJSDispatch2 *objthis) {
        (void)numparams;
        (void)param;
        if(result) {
            result->Clear();
        }
        EmotePlayer *self = motionResolveEmoteInstance(objthis);
        if(self) {
            if(result) {
                *result = self->getVariableKeys();
            }
            return TJS_S_OK;
        }
        if(result) {
            *result = StorageT::ref();
        }
        return TJS_S_OK;
    }

    template <class StorageT>
    tjs_error motionEmoteVaribleKeysSet(tTJSVariant *result, tjs_int numparams,
                                        tTJSVariant **param,
                                        iTJSDispatch2 *objthis) {
        if(result) {
            result->Clear();
        }
        const tTJSVariant *incoming =
            (numparams > 0 && param && param[0]) ? param[0] : nullptr;
        // EmotePlayer exposes no variableKeys setter: accept the write on
        // instances as a no-op instead of throwing, and keep a class-object
        // fallback value for reads back from the class object.
        if(motionResolveEmoteInstance(objthis)) {
            return TJS_S_OK;
        }
        if(incoming) {
            StorageT::ref() = *incoming;
        } else {
            StorageT::ref().Clear();
        }
        return TJS_S_OK;
    }

} // namespace
'''
if mp_src.count("motionPlayerVaribleKeysGet") == 0:
    if mp_src.count(mp_helper_anchor) != 1:
        raise SystemExit(
            f"motionplayer/main.cpp: expected 1 '#include \"log/TVPLog.h\"' anchor, got {mp_src.count(mp_helper_anchor)}")
    mp_src = mp_src.replace(mp_helper_anchor, mp_helper_anchor + mp_helper_code, 1)
    print("[krkr2] Installed motionplayer class-object-safe varibleKeys callbacks in main.cpp OK.")

# Player block (Motion.Player): unique context anchor.
mp_player_old = """    // The retail motionplayer exposes this misspelled alias and Sabbat of the
    // Witch reads it for the non-emote branch
    // (system/MotionAffineSourceLayer.tjs:808, marked \"XXX typo on the plugin
    // side\" there). Keep it spelled as shipped.
    NCB_PROPERTY_RO(varibleKeys, getVariableKeys);
"""
mp_player_new = """    // The retail motionplayer exposes this misspelled alias and Sabbat of the
    // Witch reads it for the non-emote branch
    // (system/MotionAffineSourceLayer.tjs:808, marked \"XXX typo on the plugin
    // side\" there). Keep it spelled as shipped.
    // [DSH-PATCH-motionplayer-varibleKeys] startup.tjs(2) writes
    // Motion.Player.varibleKeys on the CLASS object, so use class-object-safe
    // raw callbacks instead of NCB_PROPERTY_RO.
    NCB_PROPERTY_RAW_CALLBACK(varibleKeys,
                              motionPlayerVaribleKeysGet<MotionPlayerVaribleKeysStorage>,
                              motionPlayerVaribleKeysSet<MotionPlayerVaribleKeysStorage>,
                              0);
"""
if mp_player_old in mp_src:
    if mp_src.count(mp_player_old) != 1:
        raise SystemExit(
            f"motionplayer/main.cpp Player block: expected 1 varibleKeys anchor, got {mp_src.count(mp_player_old)}")
    mp_src = mp_src.replace(mp_player_old, mp_player_new, 1)
    print("[krkr2] Patched <Player>.varibleKeys -> class-object-safe RawCallback OK.")
elif "motionPlayerVaribleKeysGet<MotionPlayerVaribleKeysStorage>" not in mp_src:
    raise SystemExit("motionplayer/main.cpp Player block: varibleKeys anchor not found")

# EmotePlayer + D3DEmotePlayer blocks share identical text; patch by order
# (EmotePlayer registration first, D3DEmotePlayer registration second).
mp_emote_old = """    // Misspelled alias expected by system/MotionAffineSourceLayer.tjs:808.
    NCB_PROPERTY_RO(varibleKeys, getVariableKeys);
"""
mp_emote_new = """    // Misspelled alias expected by system/MotionAffineSourceLayer.tjs:808.
    // [DSH-PATCH-motionplayer-varibleKeys] class-object-safe raw callbacks.
    NCB_PROPERTY_RAW_CALLBACK(varibleKeys,
                              motionEmoteVaribleKeysGet<%s>,
                              motionEmoteVaribleKeysSet<%s>,
                              0);
"""
if mp_src.count(mp_emote_old) != 2:
    raise SystemExit(
        f"motionplayer/main.cpp Emote blocks: expected 2 varibleKeys anchors, got {mp_src.count(mp_emote_old)}")
for i, store in enumerate(("MotionEmoteVaribleKeysStorage", "MotionD3DEmoteVaribleKeysStorage")):
    if mp_src.count(mp_emote_old) != 2 - i:
        raise SystemExit(
            f"motionplayer/main.cpp: {store} anchor count drifted to {mp_src.count(mp_emote_old)} (expected {2 - i})")
    mp_src = mp_src.replace(mp_emote_old, mp_emote_new % (store, store), 1)
print("[krkr2] Patched <EmotePlayer>/<D3DEmotePlayer>.varibleKeys -> class-object-safe RawCallback OK.")
mp_main.write_text(mp_src, encoding="utf-8")

# 4. Sync psbfile sources (keeping Shinki's CMakeLists.txt)
psb_count = 0
for f in sorted((up / "cpp/plugins/psbfile").rglob("*")):
    if f.is_file() and f.suffix in {".cpp", ".h", ".hpp"}:
        rel = f.relative_to(up / "cpp/plugins/psbfile")
        dst = src / "cpp/plugins/psbfile" / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(f, dst)
        psb_count += 1
print(f"[krkr2] Synced {psb_count} psbfile source files (native TJS Dictionary root + fixes) OK.")

# 5. Copy 6 zero-GPL universal plugins directly from upstream 2468785842/krkr2
up_plugins = [
    "packinone.cpp",
    "layerExBTOA.cpp",
    "LayerExRaster.cpp",
    "LayerExAreaAverage.cpp",
    "util_generic.cpp",
    "util_generic.h",
    "lzfs.cpp",
    "lzfs.h",
]
for fn in up_plugins:
    shutil.copy2(up / "cpp/plugins" / fn, src / "cpp/plugins" / fn)
print(f"[krkr2] Copied {len(up_plugins)} zero-GPL plugin files from upstream OK.")

# 6. Write self-contained zero-dependency C++17 json.dll (evalJSON / evalJSONStorage / saveJSON / toJSONString)
#    Supports RFC 8259 + Kirikiri relaxed syntax (comments, single quotes, '=' / '=>', ';', null / void)
#    without requiring nlohmann_json in vcpkg.json.
json_plugin_path = src / "cpp/plugins/json/jsonPlugin.cpp"
json_plugin_path.parent.mkdir(parents=True, exist_ok=True)
json_plugin_path.write_text(r'''// Clean-room zero-dependency json.dll plugin for LilaSGal / KrKr2.
// Implements Scripts.evalJSON, evalJSONStorage, saveJSON, toJSONString.
#include "tp_stub.h"
#include "ncbind.hpp"

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <stdexcept>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#define NCB_MODULE_NAME TJS_W("json.dll")

namespace {

    struct JsonVal {
        enum class Kind { Null, Bool, Int, Real, String, Array, Object };
        Kind kind = Kind::Null;
        bool bval = false;
        std::int64_t ival = 0;
        double dval = 0.0;
        std::string sval;
        std::vector<JsonVal> arr;
        std::vector<std::pair<std::string, JsonVal>> obj;

        static JsonVal MakeNull() { return JsonVal{}; }
        static JsonVal MakeBool(bool v) {
            JsonVal j;
            j.kind = Kind::Bool;
            j.bval = v;
            return j;
        }
        static JsonVal MakeInt(std::int64_t v) {
            JsonVal j;
            j.kind = Kind::Int;
            j.ival = v;
            return j;
        }
        static JsonVal MakeReal(double v) {
            JsonVal j;
            j.kind = Kind::Real;
            j.dval = v;
            return j;
        }
        static JsonVal MakeString(std::string v) {
            JsonVal j;
            j.kind = Kind::String;
            j.sval = std::move(v);
            return j;
        }
        static JsonVal MakeArray() {
            JsonVal j;
            j.kind = Kind::Array;
            return j;
        }
        static JsonVal MakeObject() {
            JsonVal j;
            j.kind = Kind::Object;
            return j;
        }
    };

    void AppendUtf8(std::string &out, std::uint32_t cp) {
        if(cp <= 0x7Fu) {
            out.push_back(static_cast<char>(cp));
        } else if(cp <= 0x7FFu) {
            out.push_back(static_cast<char>(0xC0u | (cp >> 6)));
            out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
        } else if(cp <= 0xFFFFu) {
            out.push_back(static_cast<char>(0xE0u | (cp >> 12)));
            out.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
            out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
        } else if(cp <= 0x10FFFFu) {
            out.push_back(static_cast<char>(0xF0u | (cp >> 18)));
            out.push_back(static_cast<char>(0x80u | ((cp >> 12) & 0x3Fu)));
            out.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
            out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
        }
    }

    class JsonParser {
    public:
        explicit JsonParser(std::string_view input) : s_(input) {
            if(s_.size() >= 3 && static_cast<unsigned char>(s_[0]) == 0xEF &&
               static_cast<unsigned char>(s_[1]) == 0xBB &&
               static_cast<unsigned char>(s_[2]) == 0xBF) {
                pos_ = 3;
            }
        }

        JsonVal ParseRoot() {
            SkipWS();
            if(pos_ >= s_.size())
                return JsonVal::MakeNull();
            JsonVal v = ParseValue(0);
            SkipWS();
            return v;
        }

    private:
        std::string_view s_;
        std::size_t pos_ = 0;

        static bool IsHex(char c) {
            return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') ||
                (c >= 'A' && c <= 'F');
        }
        static unsigned HexVal(char c) {
            if(c >= '0' && c <= '9')
                return static_cast<unsigned>(c - '0');
            if(c >= 'a' && c <= 'f')
                return static_cast<unsigned>(c - 'a' + 10);
            return static_cast<unsigned>(c - 'A' + 10);
        }

        void SkipWS() {
            while(pos_ < s_.size()) {
                char c = s_[pos_];
                if(c == ' ' || c == '\t' || c == '\r' || c == '\n') {
                    ++pos_;
                    continue;
                }
                if(c == '/' && pos_ + 1 < s_.size()) {
                    if(s_[pos_ + 1] == '/') {
                        pos_ += 2;
                        while(pos_ < s_.size() && s_[pos_] != '\n')
                            ++pos_;
                        continue;
                    }
                    if(s_[pos_ + 1] == '*') {
                        pos_ += 2;
                        while(pos_ + 1 < s_.size() &&
                              !(s_[pos_] == '*' && s_[pos_ + 1] == '/'))
                            ++pos_;
                        pos_ = (pos_ + 1 < s_.size()) ? (pos_ + 2) : s_.size();
                        continue;
                    }
                }
                if(c == '#') {
                    while(pos_ < s_.size() && s_[pos_] != '\n')
                        ++pos_;
                    continue;
                }
                break;
            }
        }

        std::uint32_t ParseHex4() {
            if(pos_ + 4 > s_.size())
                throw std::runtime_error("JSON: truncated \\u escape");
            std::uint32_t v = 0;
            for(int i = 0; i < 4; ++i) {
                char c = s_[pos_++];
                if(!IsHex(c))
                    throw std::runtime_error("JSON: invalid hex digit");
                v = (v << 4) | HexVal(c);
            }
            return v;
        }

        std::string ParseString(char quote) {
            ++pos_; // skip opening quote
            std::string out;
            while(pos_ < s_.size()) {
                char c = s_[pos_++];
                if(c == quote)
                    return out;
                if(c == '\\' && pos_ < s_.size()) {
                    char esc = s_[pos_++];
                    switch(esc) {
                        case '"': out.push_back('"'); break;
                        case '\'': out.push_back('\''); break;
                        case '\\': out.push_back('\\'); break;
                        case '/': out.push_back('/'); break;
                        case 'b': out.push_back('\b'); break;
                        case 'f': out.push_back('\f'); break;
                        case 'n': out.push_back('\n'); break;
                        case 'r': out.push_back('\r'); break;
                        case 't': out.push_back('\t'); break;
                        case 'u': {
                            std::uint32_t cp = ParseHex4();
                            if(cp >= 0xD800u && cp <= 0xDBFFu &&
                               pos_ + 6 <= s_.size() && s_[pos_] == '\\' &&
                               s_[pos_ + 1] == 'u') {
                                pos_ += 2;
                                std::uint32_t low = ParseHex4();
                                if(low >= 0xDC00u && low <= 0xDFFFu) {
                                    cp = 0x10000u +
                                        (((cp - 0xD800u) << 10) |
                                         (low - 0xDC00u));
                                }
                            }
                            AppendUtf8(out, cp);
                            break;
                        }
                        default:
                            out.push_back(esc);
                            break;
                    }
                } else {
                    out.push_back(c);
                }
            }
            throw std::runtime_error("JSON: unterminated string");
        }

        std::string ParseKey() {
            SkipWS();
            if(pos_ < s_.size() && (s_[pos_] == '"' || s_[pos_] == '\''))
                return ParseString(s_[pos_]);
            std::size_t start = pos_;
            while(pos_ < s_.size()) {
                unsigned char c = static_cast<unsigned char>(s_[pos_]);
                if(c <= ' ' || c == ':' || c == '=' || c == ',' || c == ';' ||
                   c == '}' || c == ']')
                    break;
                ++pos_;
            }
            if(pos_ == start)
                throw std::runtime_error("JSON: expected object key");
            return std::string(s_.substr(start, pos_ - start));
        }

        JsonVal ParseNumber() {
            std::size_t start = pos_;
            bool isFloat = false;
            if(pos_ < s_.size() && (s_[pos_] == '-' || s_[pos_] == '+'))
                ++pos_;
            while(pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9')
                ++pos_;
            if(pos_ < s_.size() && s_[pos_] == '.') {
                isFloat = true;
                ++pos_;
                while(pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9')
                    ++pos_;
            }
            if(pos_ < s_.size() && (s_[pos_] == 'e' || s_[pos_] == 'E')) {
                isFloat = true;
                ++pos_;
                if(pos_ < s_.size() && (s_[pos_] == '+' || s_[pos_] == '-'))
                    ++pos_;
                while(pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9')
                    ++pos_;
            }
            std::string tok(s_.substr(start, pos_ - start));
            if(tok.empty() || tok == "-" || tok == "+")
                throw std::runtime_error("JSON: invalid number");
            if(!isFloat) {
                char *endp = nullptr;
                long long v = std::strtoll(tok.c_str(), &endp, 10);
                if(endp && *endp == '\0')
                    return JsonVal::MakeInt(static_cast<std::int64_t>(v));
            }
            char *endp = nullptr;
            double dv = std::strtod(tok.c_str(), &endp);
            if(!endp || *endp != '\0')
                throw std::runtime_error("JSON: invalid number");
            return JsonVal::MakeReal(dv);
        }

        JsonVal ParseValue(int depth) {
            if(depth > 128)
                throw std::runtime_error("JSON: nesting too deep");
            SkipWS();
            if(pos_ >= s_.size())
                throw std::runtime_error("JSON: unexpected end of input");
            char c = s_[pos_];
            if(c == '"' || c == '\'')
                return JsonVal::MakeString(ParseString(c));
            if(c == '[') {
                ++pos_;
                JsonVal arr = JsonVal::MakeArray();
                SkipWS();
                if(pos_ < s_.size() && s_[pos_] == ']') {
                    ++pos_;
                    return arr;
                }
                while(pos_ < s_.size()) {
                    arr.arr.push_back(ParseValue(depth + 1));
                    SkipWS();
                    if(pos_ < s_.size() &&
                       (s_[pos_] == ',' || s_[pos_] == ';')) {
                        ++pos_;
                        SkipWS();
                        if(pos_ < s_.size() && s_[pos_] == ']') {
                            ++pos_;
                            return arr;
                        }
                        continue;
                    }
                    if(pos_ < s_.size() && s_[pos_] == ']') {
                        ++pos_;
                        return arr;
                    }
                    throw std::runtime_error("JSON: expected ',' or ']'");
                }
                throw std::runtime_error("JSON: unterminated array");
            }
            if(c == '{') {
                ++pos_;
                JsonVal obj = JsonVal::MakeObject();
                SkipWS();
                if(pos_ < s_.size() && s_[pos_] == '}') {
                    ++pos_;
                    return obj;
                }
                while(pos_ < s_.size()) {
                    std::string key = ParseKey();
                    SkipWS();
                    if(pos_ < s_.size() && s_[pos_] == ':') {
                        ++pos_;
                    } else if(pos_ < s_.size() && s_[pos_] == '=') {
                        ++pos_;
                        if(pos_ < s_.size() && s_[pos_] == '>')
                            ++pos_;
                    } else {
                        throw std::runtime_error("JSON: expected ':' or '='");
                    }
                    JsonVal val = ParseValue(depth + 1);
                    bool replaced = false;
                    for(auto &kv : obj.obj) {
                        if(kv.first == key) {
                            kv.second = std::move(val);
                            replaced = true;
                            break;
                        }
                    }
                    if(!replaced)
                        obj.obj.emplace_back(std::move(key), std::move(val));
                    SkipWS();
                    if(pos_ < s_.size() &&
                       (s_[pos_] == ',' || s_[pos_] == ';')) {
                        ++pos_;
                        SkipWS();
                        if(pos_ < s_.size() && s_[pos_] == '}') {
                            ++pos_;
                            return obj;
                        }
                        continue;
                    }
                    if(pos_ < s_.size() && s_[pos_] == '}') {
                        ++pos_;
                        return obj;
                    }
                    throw std::runtime_error("JSON: expected ',' or '}'");
                }
                throw std::runtime_error("JSON: unterminated object");
            }
            if(c == '-' || c == '+' || (c >= '0' && c <= '9'))
                return ParseNumber();
            if(s_.substr(pos_, 4) == "true") {
                pos_ += 4;
                return JsonVal::MakeBool(true);
            }
            if(s_.substr(pos_, 5) == "false") {
                pos_ += 5;
                return JsonVal::MakeBool(false);
            }
            if(s_.substr(pos_, 4) == "null" || s_.substr(pos_, 4) == "void") {
                pos_ += 4;
                return JsonVal::MakeNull();
            }
            throw std::runtime_error("JSON: unexpected token");
        }
    };

    void EscapeJsonString(std::string &out, const std::string &s) {
        out.push_back('"');
        for(unsigned char c : s) {
            switch(c) {
                case '"': out += "\\\""; break;
                case '\\': out += "\\\\"; break;
                case '\b': out += "\\b"; break;
                case '\f': out += "\\f"; break;
                case '\n': out += "\\n"; break;
                case '\r': out += "\\r"; break;
                case '\t': out += "\\t"; break;
                default:
                    if(c < 0x20) {
                        char buf[8];
                        std::snprintf(buf, sizeof(buf), "\\u%04x", c);
                        out += buf;
                    } else {
                        out.push_back(static_cast<char>(c));
                    }
                    break;
            }
        }
        out.push_back('"');
    }

    void SerializeVal(std::string &out, const JsonVal &v, int indent,
                      const char *nl) {
        switch(v.kind) {
            case JsonVal::Kind::Null:
                out += "null";
                break;
            case JsonVal::Kind::Bool:
                out += (v.bval ? "true" : "false");
                break;
            case JsonVal::Kind::Int:
                out += std::to_string(v.ival);
                break;
            case JsonVal::Kind::Real: {
                if(!std::isfinite(v.dval)) {
                    out += "null";
                } else {
                    char buf[64];
                    std::snprintf(buf, sizeof(buf), "%.17g", v.dval);
                    out += buf;
                }
                break;
            }
            case JsonVal::Kind::String:
                EscapeJsonString(out, v.sval);
                break;
            case JsonVal::Kind::Array: {
                if(v.arr.empty()) {
                    out += "[]";
                    break;
                }
                out += "[";
                out += nl;
                for(std::size_t i = 0; i < v.arr.size(); ++i) {
                    out.append(static_cast<std::size_t>(indent + 1), ' ');
                    SerializeVal(out, v.arr[i], indent + 1, nl);
                    if(i + 1 < v.arr.size())
                        out.push_back(',');
                    out += nl;
                }
                out.append(static_cast<std::size_t>(indent), ' ');
                out.push_back(']');
                break;
            }
            case JsonVal::Kind::Object: {
                if(v.obj.empty()) {
                    out += "{}";
                    break;
                }
                out += "{";
                out += nl;
                for(std::size_t i = 0; i < v.obj.size(); ++i) {
                    out.append(static_cast<std::size_t>(indent + 1), ' ');
                    EscapeJsonString(out, v.obj[i].first);
                    out += ": ";
                    SerializeVal(out, v.obj[i].second, indent + 1, nl);
                    if(i + 1 < v.obj.size())
                        out.push_back(',');
                    out += nl;
                }
                out.append(static_cast<std::size_t>(indent), ' ');
                out.push_back('}');
                break;
            }
        }
    }

    std::string ToUtf8(const tTJSVariant &v) { return ttstr{ v }.AsStdString(); }
    tTJSVariant FromUtf8(const std::string &s) { return tTJSVariant(ttstr{ s }); }

    JsonVal JsonFromVariant(const tTJSVariant &v);

    class MemberCollector : public tTJSDispatch {
    public:
        explicit MemberCollector(JsonVal *obj) : obj_(obj) {}
        tjs_error FuncCall(tjs_uint32, const tjs_char *membername, tjs_uint32 *,
                           tTJSVariant *result, tjs_int numparams,
                           tTJSVariant **param, iTJSDispatch2 *) override {
            if(membername)
                return TJS_E_MEMBERNOTFOUND;
            if(numparams > 2) {
                const tTVInteger flags = param[1]->AsInteger();
                if(!(flags & TJS_HIDDENMEMBER)) {
                    obj_->obj.emplace_back(ToUtf8(*param[0]),
                                           JsonFromVariant(*param[2]));
                }
            }
            if(result)
                *result = true;
            return TJS_S_OK;
        }
    private:
        JsonVal *obj_;
    };

    JsonVal JsonFromVariant(const tTJSVariant &v) {
        switch(v.Type()) {
            case tvtInteger:
                return JsonVal::MakeInt(static_cast<std::int64_t>(v.AsInteger()));
            case tvtReal:
                return JsonVal::MakeReal(static_cast<double>(v.AsReal()));
            case tvtString:
                return JsonVal::MakeString(ToUtf8(v));
            case tvtObject: {
                iTJSDispatch2 *obj = v.AsObjectNoAddRef();
                if(!obj)
                    return JsonVal::MakeNull();
                if(obj->IsInstanceOf(TJS_IGNOREPROP, nullptr, nullptr,
                                     TJS_W("Array"), obj) == TJS_S_TRUE) {
                    JsonVal arr = JsonVal::MakeArray();
                    const tjs_int count = TJSGetArrayElementCount(obj);
                    arr.arr.reserve(static_cast<std::size_t>(count > 0 ? count : 0));
                    for(tjs_int i = 0; i < count; ++i) {
                        tTJSVariant elem;
                        if(obj->PropGetByNum(TJS_IGNOREPROP, i, &elem, obj) == TJS_S_OK)
                            arr.arr.push_back(JsonFromVariant(elem));
                        else
                            arr.arr.push_back(JsonVal::MakeNull());
                    }
                    return arr;
                }
                JsonVal dict = JsonVal::MakeObject();
                MemberCollector collector(&dict);
                tTJSVariantClosure closure(&collector);
                obj->EnumMembers(TJS_IGNOREPROP, &closure, obj);
                return dict;
            }
            default:
                return JsonVal::MakeNull();
        }
    }

    void VariantFromJson(const JsonVal &v, tTJSVariant &out) {
        switch(v.kind) {
            case JsonVal::Kind::Null:
                out.Clear();
                break;
            case JsonVal::Kind::Bool:
                out = tTJSVariant(v.bval ? 1 : 0);
                break;
            case JsonVal::Kind::Int:
                out = tTJSVariant(static_cast<tTVInteger>(v.ival));
                break;
            case JsonVal::Kind::Real:
                out = tTJSVariant(static_cast<tTVReal>(v.dval));
                break;
            case JsonVal::Kind::String:
                out = FromUtf8(v.sval);
                break;
            case JsonVal::Kind::Array: {
                iTJSDispatch2 *arr = TJSCreateArrayObject();
                out = tTJSVariant(arr, arr);
                arr->Release();
                iTJSDispatch2 *target = out.AsObjectNoAddRef();
                tjs_int idx = 0;
                for(const auto &elem : v.arr) {
                    tTJSVariant ev;
                    VariantFromJson(elem, ev);
                    target->PropSetByNum(TJS_MEMBERENSURE, idx++, &ev, target);
                }
                break;
            }
            case JsonVal::Kind::Object: {
                iTJSDispatch2 *dic = TJSCreateDictionaryObject();
                out = tTJSVariant(dic, dic);
                dic->Release();
                iTJSDispatch2 *target = out.AsObjectNoAddRef();
                for(const auto &kv : v.obj) {
                    tTJSVariant ev;
                    VariantFromJson(kv.second, ev);
                    ttstr key(kv.first);
                    target->PropSet(TJS_MEMBERENSURE, key.c_str(), nullptr, &ev, target);
                }
                break;
            }
        }
    }

    std::string ReadStorageText(const ttstr &filename, bool utf8) {
        if(utf8) {
            std::unique_ptr<tTJSBinaryStream> stream(
                TVPCreateStream(filename, TJS_BS_READ));
            if(!stream)
                TVPThrowExceptionMessage(TJS_W("cannot open JSON storage: %1"), filename);
            const tjs_uint64 sz = stream->GetSize();
            std::string buf(static_cast<std::size_t>(sz), '\0');
            if(sz > 0)
                stream->ReadBuffer(buf.data(), static_cast<tjs_uint>(sz));
            return buf;
        }
        std::unique_ptr<iTJSTextReadStream> stream(
            TVPCreateTextStreamForRead(filename, TJS_W("")));
        if(!stream)
            TVPThrowExceptionMessage(TJS_W("cannot open JSON storage: %1"), filename);
        ttstr content;
        stream->Read(content, 0);
        return content.AsStdString();
    }

    void WriteStorageText(const ttstr &filename, const std::string &content) {
        std::unique_ptr<tTJSBinaryStream> stream(
            TVPCreateStream(filename, TJS_BS_WRITE));
        if(!stream)
            TVPThrowExceptionMessage(TJS_W("cannot write JSON storage: %1"), filename);
        if(!content.empty())
            stream->WriteBuffer(content.data(), static_cast<tjs_uint>(content.size()));
    }

    struct ScriptsJson {
        static tjs_error evalJSON(tTJSVariant *result, tjs_int numparams,
                                  tTJSVariant **param, iTJSDispatch2 *) {
            if(numparams < 1)
                return TJS_E_BADPARAMCOUNT;
            try {
                JsonParser parser(ToUtf8(*param[0]));
                JsonVal val = parser.ParseRoot();
                if(result)
                    VariantFromJson(val, *result);
            } catch(const std::exception &e) {
                TVPThrowExceptionMessage(TJS_W("evalJSON failed: %1"), ttstr(e.what()));
            }
            return TJS_S_OK;
        }

        static tjs_error evalJSONStorage(tTJSVariant *result, tjs_int numparams,
                                         tTJSVariant **param, iTJSDispatch2 *) {
            if(numparams < 1)
                return TJS_E_BADPARAMCOUNT;
            const ttstr filename{ *param[0] };
            const bool utf8 = numparams > 1 && static_cast<tjs_int>(*param[1]) != 0;
            try {
                std::string text = ReadStorageText(filename, utf8);
                JsonParser parser(text);
                JsonVal val = parser.ParseRoot();
                if(result)
                    VariantFromJson(val, *result);
            } catch(const std::exception &e) {
                TVPThrowExceptionMessage(TJS_W("evalJSONStorage failed: %1"), ttstr(e.what()));
            }
            return TJS_S_OK;
        }

        static tjs_error saveJSON(tTJSVariant *result, tjs_int numparams,
                                  tTJSVariant **param, iTJSDispatch2 *) {
            if(numparams < 2)
                return TJS_E_BADPARAMCOUNT;
            const ttstr filename{ *param[0] };
            const int newline = numparams > 3 ? static_cast<tjs_int>(*param[3]) : 0;
            bool saved = true;
            try {
                std::string out;
                SerializeVal(out, JsonFromVariant(*param[1]), 0,
                             newline == 0 ? "\r\n" : "\n");
                WriteStorageText(filename, out);
            } catch(...) {
                TVPAddLog(TJS_W("saveJSON: ") + filename);
                saved = false;
            }
            if(result)
                *result = saved;
            return TJS_S_OK;
        }

        static tjs_error toJSONString(tTJSVariant *result, tjs_int numparams,
                                      tTJSVariant **param, iTJSDispatch2 *) {
            if(numparams < 1)
                return TJS_E_BADPARAMCOUNT;
            const int newline = numparams > 1 ? static_cast<tjs_int>(*param[1]) : 0;
            std::string out;
            SerializeVal(out, JsonFromVariant(*param[0]), 0,
                         newline == 0 ? "\r\n" : "\n");
            if(result)
                *result = FromUtf8(out);
            return TJS_S_OK;
        }
    };

} // namespace

NCB_ATTACH_CLASS(ScriptsJson, Scripts) {
    RawCallback("evalJSON", &ScriptsJson::evalJSON, TJS_STATICMEMBER);
    RawCallback("evalJSONStorage", &ScriptsJson::evalJSONStorage, TJS_STATICMEMBER);
    RawCallback("saveJSON", &ScriptsJson::saveJSON, TJS_STATICMEMBER);
    RawCallback("toJSONString", &ScriptsJson::toJSONString, TJS_STATICMEMBER);
}
''', encoding="utf-8")
print("[krkr2] Wrote clean-room zero-dependency cpp/plugins/json/jsonPlugin.cpp OK.")

# 7. Patch cpp/plugins/CMakeLists.txt to compile & force-load all 7 new plugins (PUBLIC sources)
#    and propagate log/ include dir + fmt/spdlog/lz4 PUBLIC targets.
pl_cmake = src / "cpp/plugins/CMakeLists.txt"
pl_txt = pl_cmake.read_text(encoding="utf-8")
repls = [
    (
        "Add 7 new plugins to krkr2plugin PUBLIC sources",
        "    csvParser.cpp\n    layerExMovie.cpp\n",
        "    csvParser.cpp\n"
        "    packinone.cpp\n"
        "    layerExMovie.cpp\n"
        "    layerExBTOA.cpp\n"
        "    LayerExRaster.cpp\n"
        "    LayerExAreaAverage.cpp\n"
        "    util_generic.cpp\n"
        "    lzfs.cpp\n"
        "    json/jsonPlugin.cpp\n",
    ),
    (
        "Expose cpp/core/log include dir",
        "    ${KRKR2CORE_PATH}/base\n",
        "    ${KRKR2CORE_PATH}/base\n"
        "    ${KRKR2CORE_PATH}/log\n",
    ),
    (
        "Promote fmt/spdlog to PUBLIC and link lz4::lz4 PUBLIC for lzfs.cpp",
        "find_package(fmt CONFIG REQUIRED)\n"
        "target_link_libraries(${PROJECT_NAME} PRIVATE fmt::fmt)\n\n"
        "find_package(spdlog CONFIG REQUIRED)\n"
        "target_link_libraries(${PROJECT_NAME} PRIVATE spdlog::spdlog)",
        "find_package(fmt CONFIG REQUIRED)\n"
        "target_link_libraries(${PROJECT_NAME} PUBLIC fmt::fmt)\n\n"
        "find_package(spdlog CONFIG REQUIRED)\n"
        "target_link_libraries(${PROJECT_NAME} PUBLIC spdlog::spdlog)\n\n"
        "find_package(lz4 CONFIG REQUIRED)\n"
        "target_link_libraries(${PROJECT_NAME} PUBLIC lz4::lz4)",
    ),
]
for label, old, new in repls:
    if pl_txt.count(old) != 1:
        raise SystemExit(f"cpp/plugins/CMakeLists.txt: expected 1 match for {label}, got {pl_txt.count(old)}")
    pl_txt = pl_txt.replace(old, new, 1)
    print(f"[krkr2] Patched cpp/plugins/CMakeLists.txt: {label}")
pl_cmake.write_text(pl_txt, encoding="utf-8")
PY

echo "[krkr2] Patching shinki/static_link.rs to retain all built-in NCB plugins via -force_load on iOS..."
python3 - "${SRC_DIR}/shinki/static_link.rs" << 'PY'
import pathlib, sys

p = pathlib.Path(sys.argv[1])
txt = p.read_text(encoding="utf-8")
old = """    let mut inputs = if static_build {
        vec![LinkInput::Archive(0)]
    } else {
        vec![LinkInput::Whole(true), LinkInput::Archive(0), LinkInput::Whole(false)]
    };"""
new = """    // Retain all CMake-propagated NCB plugin registrars (motionplayer, layerExDraw,
    // KAGParserEx, ScriptsEx, TextRender, getSample, psbfile, psdfile, fstat, etc.)
    // on iOS static closure builds as well as Android dynamic builds.
    let mut inputs = vec![LinkInput::Whole(true), LinkInput::Archive(0), LinkInput::Whole(false)];"""
if old not in txt:
    raise SystemExit("Expected static_build inputs block not found in shinki/static_link.rs")
p.write_text(txt.replace(old, new, 1), encoding="utf-8")
print("[krkr2] Patched shinki/static_link.rs OK (Archive(0) force-loaded on iOS).")
PY

echo "[krkr2] Patching RenderManager_ogl.cpp to restore FBO/viewport after glReadPixels and invalidate readback PixelData on GPU writes..."
python3 - "${SRC_DIR}/cpp/core/visual/ogl/RenderManager_ogl.cpp" << 'PY'
import pathlib, sys

p = pathlib.Path(sys.argv[1])
txt = p.read_text(encoding="utf-8")

patches = [
    (
        "GetPoint FBO restore",
        """        unsigned long clr = 0;
        TVPSetRenderTarget(texture);
        glViewport(0, 0, internalW, internalH);
        glPixelStorei(GL_PACK_ALIGNMENT, 4);
        glReadPixels(x * _scaleW, y * _scaleH, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE,
                     &clr);
        return clr;""",
        """        unsigned long clr = 0;
        const bool hadFBO = _CurrentFBOValid;
        const GLuint prevTarget = _CurrentRenderTarget;
        TVPSetRenderTarget(texture);
        glViewport(0, 0, internalW, internalH);
        glPixelStorei(GL_PACK_ALIGNMENT, 4);
        glReadPixels(x * _scaleW, y * _scaleH, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE,
                     &clr);
        if(hadFBO && prevTarget) {
            TVPSetRenderTarget(prevTarget);
        } else {
            _RestoreGLStatues();
        }
        return clr;""",
    ),
    (
        "AsTarget read-only PixelData invalidation",
        """    void AsTarget() override {
        SyncPixel();
        TVPSetRenderTarget(texture);
    }""",
        """    void AsTarget() override {
        SyncPixel();
        if(PixelData) {
            delete[] PixelData;
            PixelData = nullptr;
            PixelDataCounter = 0;
        }
        TVPSetRenderTarget(texture);
    }""",
    ),
    (
        "RestoreNormalSize FBO restore",
        """        method->Apply();
        TVPSetRenderTarget(newtex);""",
        """        const bool hadFBO = _CurrentFBOValid;
        const GLuint prevTarget = _CurrentRenderTarget;
        const GLuint oldTex = texture;
        method->Apply();
        TVPSetRenderTarget(newtex);""",
    ),
    (
        "RestoreNormalSize FBO restore epilogue",
        """        _totalVMemSize += internalW * internalH * getPixelSize();
        _scaleW = _scaleH = 1;
        return true;""",
        """        _totalVMemSize += internalW * internalH * getPixelSize();
        _scaleW = _scaleH = 1;
        if(hadFBO && prevTarget && prevTarget != oldTex) {
            TVPSetRenderTarget(prevTarget);
        } else if(!hadFBO) {
            _RestoreGLStatues();
        }
        return true;""",
    ),
    (
        "GetScanLineForRead FBO & viewport restore",
        """            TVPSetRenderTarget(texture);
            glViewport(0, 0, internalW, internalH);
            glPixelStorei(GL_PACK_ALIGNMENT,
                          4); // always dword aligned
            glReadPixels(0, 0, internalW, internalH, GL_RGBA, GL_UNSIGNED_BYTE,
                         PixelData);
        }""",
        """            const bool hadFBO = _CurrentFBOValid;
            const GLuint prevTarget = _CurrentRenderTarget;
            TVPSetRenderTarget(texture);
            glViewport(0, 0, internalW, internalH);
            glPixelStorei(GL_PACK_ALIGNMENT,
                          4); // always dword aligned
            glReadPixels(0, 0, internalW, internalH, GL_RGBA, GL_UNSIGNED_BYTE,
                         PixelData);
            if(hadFBO && prevTarget) {
                TVPSetRenderTarget(prevTarget);
            } else {
                _RestoreGLStatues();
            }
        }""",
    ),
]

for label, old, new in patches:
    count = txt.count(old)
    if count != 1:
        raise SystemExit(f"Expected exactly 1 match for {label}, found {count}")
    txt = txt.replace(old, new, 1)
    print(f"[krkr2] Patched RenderManager_ogl.cpp: {label}")

p.write_text(txt, encoding="utf-8")
PY

echo "[krkr2] Patching RenderUtils.h so _postUpdate has external linkage across translation units..."
python3 - "${SRC_DIR}/cpp/core/environ/RenderUtils.h" << 'PY'
import pathlib, sys

p = pathlib.Path(sys.argv[1])
txt = p.read_text(encoding="utf-8")
old = "static inline void (*_postUpdate)() = nullptr;"
new = "inline void (*_postUpdate)() = nullptr;"
if txt.count(old) != 1:
    raise SystemExit(f"Expected 1 match for _postUpdate in RenderUtils.h, found {txt.count(old)}")
p.write_text(txt.replace(old, new, 1), encoding="utf-8")
print("[krkr2] Patched RenderUtils.h OK (_postUpdate now shared across RenderManager_ogl.cpp and MainScene.cpp).")
PY

echo "[krkr2] Patching krkr2 C++ sources for r26 (WaitVSync/Show fix, PassThrough Show, vomOverlay RGBA->Metal, safe teardown, and full X-Ray diagnostics)..."
python3 - "${SRC_DIR}" << 'PY'
import pathlib, sys

root = pathlib.Path(sys.argv[1])

def patch_one(rel: str, replacements: list[tuple[str, str, str]]) -> None:
    p = root / rel
    txt = p.read_text(encoding="utf-8")
    for label, old, new in replacements:
        count = txt.count(old)
        if count != 1:
            raise SystemExit(f"{rel}: expected exactly 1 match for {label}, found {count}")
        txt = txt.replace(old, new, 1)
        print(f"[krkr2] Patched {rel}: {label}")
    p.write_text(txt, encoding="utf-8")

# 1. WindowIntf.cpp:
#    - Always call DrawDevice->Show() under embedded host even if WaitVSync is true
#      (UpdateVSyncThread is #if 0 and DeliverDrawDeviceShow is never called).
#    - Notify embedded host->frame_changed() AFTER DrawDevice->Show() so NativeSession::ready()
#      receives any newly allocated DrawBuffer texture before marking changed_.
#    - Log SetWaitVSync, SetDrawDeviceObject, and first 12 UpdateContent calls.
patch_one(
    "cpp/core/visual/WindowIntf.cpp",
    [
        (
            "Include spdlog",
            """#include "tjsCommHead.h"
#include <exception>""",
            """#include "tjsCommHead.h"
#include <exception>
#include <spdlog/spdlog.h>""",
        ),
        (
            "Log SetDrawDeviceObject",
            """        DrawDevice = tmpDrawDevice;
        DrawDevice->SetWindowInterface(const_cast<tTJSNI_BaseWindow *>(this));
        ResetDrawDevice();""",
            """        DrawDevice = tmpDrawDevice;
        DrawDevice->SetWindowInterface(const_cast<tTJSNI_BaseWindow *>(this));
        spdlog::info("SHINKI_EMU_KRKR_DBG SetDrawDeviceObject win={} dd={}",
            static_cast<const void *>(this), static_cast<const void *>(DrawDevice));
        ResetDrawDevice();""",
        ),
        (
            "Always Show() under embedded host and notify frame_changed after Show()",
            """        DrawDevice->Update();

        if(!WaitVSync)
            DrawDevice->Show();

        EndUpdate();""",
            """        DrawDevice->Update();

        const auto host = TVPGetEmbeddedSessionHost();
        if(!WaitVSync || host)
            DrawDevice->Show();

        if(host) {
            static int s_updLog = 0;
            if(s_updLog < 12) {
                ++s_updLog;
                spdlog::info("SHINKI_EMU_KRKR_DBG UpdateContent #{} win={} waitVSync={} dd={}",
                    s_updLog, static_cast<const void *>(this), WaitVSync, static_cast<const void *>(DrawDevice));
            }
            host->frame_changed(host->context, this);
        }

        EndUpdate();""",
        ),
        (
            "Log SetWaitVSync",
            """void tTJSNI_BaseWindow::SetWaitVSync(bool enable) {
    WaitVSync = enable;
    UpdateVSyncThread();
}""",
            """void tTJSNI_BaseWindow::SetWaitVSync(bool enable) {
    WaitVSync = enable;
    spdlog::info("SHINKI_EMU_KRKR_DBG SetWaitVSync win={} enable={}",
        static_cast<const void *>(this), enable);
    UpdateVSyncThread();
}""",
        ),
    ],
)

# 2. PassThroughDrawDevice.cpp:
#    - Mirror BasicDrawDevice::Show() by pushing DrawBuffer texture to form->UpdateDrawBuffer().
patch_one(
    "cpp/core/visual/impl/PassThroughDrawDevice.cpp",
    [
        (
            "Include WindowImpl, TVPWindow, and spdlog",
            """#include "WindowIntf.h"
#include "DebugIntf.h\"""",
            """#include "WindowIntf.h"
#include "WindowImpl.h"
#include "TVPWindow.h"
#include "DebugIntf.h"
#include <spdlog/spdlog.h>""",
        ),
        (
            "Forward DrawBuffer texture in PassThroughDrawDevice::Show()",
            """void tTVPPassThroughDrawDevice::Show() {
    if(Drawer) {
        // TVPDrawCursor();
        Drawer->Show();
    }
}""",
            """void tTVPPassThroughDrawDevice::Show() {
    if(Window) {
        iWindowLayer *form = Window->getForm();
        if(form && !Managers.empty()) {
            iTVPBaseBitmap *buf = Managers.back()->GetDrawBuffer();
            if(buf) {
                static int s_ptShowLog = 0;
                if(s_ptShowLog < 4) {
                    ++s_ptShowLog;
                    spdlog::info("SHINKI_EMU_KRKR_DBG PassThroughShow #{} tex={}",
                        s_ptShowLog, static_cast<const void *>(buf->GetTexture()));
                }
                form->UpdateDrawBuffer(buf->GetTexture());
            }
        }
    }
    if(Drawer) {
        // TVPDrawCursor();
        Drawer->Show();
    }
}""",
        ),
    ],
)

# 3. LayerManager.cpp:
#    - Log first 10 UpdateToDrawDevice() calls (primary visibility/opacity, child counts, update rects, DrawBuffer).
#    - Log first 24 PrimaryMouseDown() layer hit targets (coords, layer name, rect, enabled, hitThreshold).
patch_one(
    "cpp/core/visual/LayerManager.cpp",
    [
        (
            "Include spdlog",
            """#include "tjsCommHead.h"

#include "tjsArray.h\"""",
            """#include "tjsCommHead.h"
#include <spdlog/spdlog.h>

#include "tjsArray.h\"""",
        ),
        (
            "Log first 24 PrimaryMouseDown hit layer targets",
            """    tTJSNI_BaseLayer *l =
        CaptureOwner ? CaptureOwner : GetMostFrontChildAt(x, y);
    if(l) {
        l->FromPrimaryCoordinates(x, y);""",
            """    tTJSNI_BaseLayer *l =
        CaptureOwner ? CaptureOwner : GetMostFrontChildAt(x, y);
    static int s_pmdLog = 0;
    if(s_pmdLog < 24) {
        ++s_pmdLog;
        if(l) {
            spdlog::info(
                "SHINKI_EMU_KRKR_DBG PrimaryMouseDown #{} ({},{}) mb={} cap={} hit={} name={} rect=({},{},{}x{}) en={} thr={}",
                s_pmdLog, x, y, static_cast<int>(mb), CaptureOwner != nullptr,
                static_cast<const void *>(l), l->GetName().AsStdString(),
                l->GetLeft(), l->GetTop(), l->GetWidth(), l->GetHeight(),
                l->GetEnabled(), l->GetHitThreshold());
        } else {
            spdlog::info(
                "SHINKI_EMU_KRKR_DBG PrimaryMouseDown #{} ({},{}) mb={} hit=null",
                s_pmdLog, x, y, static_cast<int>(mb));
        }
    }
    if(l) {
        l->FromPrimaryCoordinates(x, y);""",
        ),
        (
            "Log first 10 UpdateToDrawDevice snapshots",
            """void tTVPLayerManager::UpdateToDrawDevice() {
    // drawdevice -> layer
    if(!Primary)
        return;
    Primary->CompleteForWindow(this);
}""",
            """void tTVPLayerManager::UpdateToDrawDevice() {
    // drawdevice -> layer
    static int s_lmLog = 0;
    if(s_lmLog < 10) {
        ++s_lmLog;
        spdlog::info(
            "SHINKI_EMU_KRKR_DBG LayerMgr::Update #{} primary={} vis={} opa={} kids={} visKids={} updRects={} drawBuf={} ({}x{})",
            s_lmLog,
            static_cast<const void *>(Primary),
            Primary ? Primary->GetVisible() : false,
            Primary ? Primary->GetOpacity() : -1,
            Primary ? static_cast<int>(Primary->GetCount()) : -1,
            Primary ? static_cast<int>(Primary->GetVisibleChildrenCount()) : -1,
            static_cast<int>(UpdateRegion.GetCount()),
            static_cast<const void *>(DrawBuffer),
            DrawBuffer ? static_cast<int>(DrawBuffer->GetWidth()) : 0,
            DrawBuffer ? static_cast<int>(DrawBuffer->GetHeight()) : 0);
    }
    if(!Primary)
        return;
    Primary->CompleteForWindow(this);
}""",
        ),
    ],
)

# 4. VideoOvlImpl.cpp:
#    - Log VideoOverlay::Open / Play / Stop / EC_COMPLETE and Open exceptions.
patch_one(
    "cpp/core/visual/impl/VideoOvlImpl.cpp",
    [
        (
            "Include spdlog",
            """#include "tjsCommHead.h"

#include <algorithm>""",
            """#include "tjsCommHead.h"
#include <spdlog/spdlog.h>

#include <algorithm>""",
        ),
        (
            "Log VideoOverlay::Open entry",
            """void tTJSNI_VideoOverlay::Open(const ttstr &_name) {
    // open

    // first, close
    Close();""",
            """void tTJSNI_VideoOverlay::Open(const ttstr &_name) {
    // open
    spdlog::info("SHINKI_EMU_KRKR_DBG VideoOverlay::Open name={} mode={}",
        _name.AsStdString(), static_cast<int>(Mode));

    // first, close
    Close();""",
        ),
        (
            "Log VideoOverlay::Open failure",
            """    } catch(...) {
        if(istream)
            istream->Release();
        Close();
        throw;
    }""",
            """    } catch(...) {
        spdlog::error("SHINKI_EMU_KRKR_DBG VideoOverlay::Open FAILED name={} mode={}",
            _name.AsStdString(), static_cast<int>(Mode));
        if(istream)
            istream->Release();
        Close();
        throw;
    }""",
        ),
        (
            "Log VideoOverlay::Play and Stop",
            """void tTJSNI_VideoOverlay::Play() {
    // start playing
    if(VideoOverlay) {
        VideoOverlay->Play();
        ClearWndProcMessages();
        if(Mode != vomMFEVR)
            SetStatus(ssPlay);
    }
}
//---------------------------------------------------------------------------
void tTJSNI_VideoOverlay::Stop() {
    // stop playing
    if(VideoOverlay) {
        VideoOverlay->Stop();
        ClearWndProcMessages();
        if(Mode != vomMFEVR)
            SetStatus(ssStop);
    }
}""",
            """void tTJSNI_VideoOverlay::Play() {
    // start playing
    spdlog::info("SHINKI_EMU_KRKR_DBG VideoOverlay::Play mode={} hasOvl={}",
        static_cast<int>(Mode), VideoOverlay != nullptr);
    if(VideoOverlay) {
        VideoOverlay->Play();
        ClearWndProcMessages();
        if(Mode != vomMFEVR)
            SetStatus(ssPlay);
    }
}
//---------------------------------------------------------------------------
void tTJSNI_VideoOverlay::Stop() {
    // stop playing
    spdlog::info("SHINKI_EMU_KRKR_DBG VideoOverlay::Stop mode={} hasOvl={}",
        static_cast<int>(Mode), VideoOverlay != nullptr);
    if(VideoOverlay) {
        VideoOverlay->Stop();
        ClearWndProcMessages();
        if(Mode != vomMFEVR)
            SetStatus(ssStop);
    }
}""",
        ),
        (
            "Log VideoOverlay::EC_COMPLETE",
            """                        case EC_COMPLETE:
                            if(Status == ssPlay) {""",
            """                        case EC_COMPLETE:
                            spdlog::info("SHINKI_EMU_KRKR_DBG VideoOverlay::EC_COMPLETE status={} loop={}",
                                static_cast<int>(Status), Loop);
                            if(Status == ssPlay) {""",
        ),
    ],
)

# 5. KRMoviePlayer.cpp:
#    - Under TVPGetEmbeddedSessionHost(), convert vomOverlay YUV420P frames to RGBA via sws_scale
#      and present them through the owner window's UpdateDrawBuffer() + host->frame_changed(),
#      so fullscreen/overlay movies are visible on Metal instead of disappearing into Cocos2d GL.
patch_one(
    "cpp/core/movie/ffmpeg/KRMoviePlayer.cpp",
    [
        (
            "Include EmbeddedSession, RenderManager, spdlog, unordered_map",
            """#include "cocos2d/YUVSprite.h"

extern std::thread::id TVPMainThreadID;

NS_KRMOVIE_BEGIN""",
            """#include "cocos2d/YUVSprite.h"
#include "EmbeddedSession.h"
#include "RenderManager.h"
#include <spdlog/spdlog.h>
#include <unordered_map>

extern std::thread::id TVPMainThreadID;

NS_KRMOVIE_BEGIN

static std::unordered_map<const VideoPresentOverlay *, tTJSNI_Window *> s_embeddedOverlayWin;
static std::unordered_map<const VideoPresentOverlay *, iTVPTexture2D *> s_embeddedOverlayTex;""",
        ),
        (
            "Release cached embedded RGBA video texture on ClearNode",
            """void VideoPresentOverlay::ClearNode() {
    if(m_pRootNode) {
        m_pRootNode->removeFromParent(), m_pRootNode = nullptr;
        m_pSprite = nullptr;
    }
}""",
            """void VideoPresentOverlay::ClearNode() {
    auto it = s_embeddedOverlayTex.find(this);
    if(it != s_embeddedOverlayTex.end()) {
        if(it->second) it->second->Release();
        s_embeddedOverlayTex.erase(it);
    }
    if(m_pRootNode) {
        m_pRootNode->removeFromParent(), m_pRootNode = nullptr;
        m_pSprite = nullptr;
    }
}""",
        ),
        (
            "Present vomOverlay frames via sws_scale RGBA texture under embedded host",
            """    if(!pic.rgba) {
        return;
    }
    if(!Visible) {
        m_pRootNode->setVisible(false);
        return;
    } else {
        m_pRootNode->setVisible(true);
    }""",
            """    if(!pic.rgba) {
        return;
    }
    if(const auto host = TVPGetEmbeddedSessionHost()) {
        if(!Visible) {
            if(m_pRootNode) m_pRootNode->setVisible(false);
            return;
        }
        if(pic.width > 0 && pic.height > 0 && pic.data[0] && pic.data[1] && pic.data[2]) {
            tTJSNI_Window *win = nullptr;
            auto wit = s_embeddedOverlayWin.find(this);
            if(wit != s_embeddedOverlayWin.end()) win = wit->second;
            if(!win) win = TVPWindowLayer::TVPGetActiveWindow();
            iWindowLayer *form = win ? win->getForm() : nullptr;
            if(win && form) {
                tjs_int winW = 0, winH = 0;
                if(auto dd = win->GetDrawDevice()) dd->GetSrcSize(winW, winH);
                if(winW <= 0 || winH <= 0) form->GetSize(winW, winH);
                if(winW <= 0 || winH <= 0) { winW = pic.width; winH = pic.height; }
                const tTVPRect &rc = GetBounds();
                int dstX = rc.left, dstY = rc.top, dstW = rc.get_width(), dstH = rc.get_height();
                if(dstW <= 0 || dstH <= 0) { dstX = 0; dstY = 0; dstW = winW; dstH = winH; }
                if(dstX < 0) { dstW += dstX; dstX = 0; }
                if(dstY < 0) { dstH += dstY; dstY = 0; }
                if(dstX + dstW > winW) dstW = winW - dstX;
                if(dstY + dstH > winH) dstH = winH - dstY;
                if(dstW > 0 && dstH > 0) {
                    iTVPTexture2D *&tex = s_embeddedOverlayTex[this];
                    if(!tex || static_cast<int>(tex->GetWidth()) != winW || static_cast<int>(tex->GetHeight()) != winH) {
                        if(tex) tex->Release();
                        tex = TVPGetRenderManager()->CreateTexture2D(
                            nullptr, 0, static_cast<unsigned int>(winW), static_cast<unsigned int>(winH),
                            TVPTextureFormat::RGBA);
                    }
                    if(tex) {
                        auto *dstBase = static_cast<uint8_t *>(tex->GetScanLineForWrite(0));
                        int dstPitch = tex->GetPitch();
                        if(dstBase && dstPitch >= winW * 4) {
                            if(dstX != 0 || dstY != 0 || dstW != winW || dstH != winH) {
                                memset(dstBase, 0, static_cast<size_t>(dstPitch) * static_cast<size_t>(winH));
                            }
                            img_convert_ctx = sws_getCachedContext(
                                img_convert_ctx,
                                pic.width, pic.height, AV_PIX_FMT_YUV420P,
                                dstW, dstH, AV_PIX_FMT_RGBA,
                                SWS_BILINEAR, nullptr, nullptr, nullptr);
                            if(img_convert_ctx) {
                                const uint8_t *srcData[4] = { pic.data[0], pic.data[1], pic.data[2], nullptr };
                                int srcStride[4] = { pic.width, pic.width / 2, pic.width / 2, 0 };
                                uint8_t *dstData[4] = { dstBase + dstY * dstPitch + dstX * 4, nullptr, nullptr, nullptr };
                                int dstStride[4] = { dstPitch, 0, 0, 0 };
                                sws_scale(img_convert_ctx, srcData, srcStride, 0, pic.height, dstData, dstStride);
                                static int s_mvFrameLog = 0;
                                if(s_mvFrameLog < 3) {
                                    ++s_mvFrameLog;
                                    spdlog::info("SHINKI_EMU_KRKR_DBG MoviePresent #{} src={}x{} dst=({},{},{}x{}) win={}x{}",
                                        s_mvFrameLog, pic.width, pic.height, dstX, dstY, dstW, dstH, winW, winH);
                                }
                                form->UpdateDrawBuffer(tex);
                                host->frame_changed(host->context, win);
                            }
                        }
                    }
                }
            }
        }
        return;
    }
    if(!Visible) {
        m_pRootNode->setVisible(false);
        return;
    } else {
        m_pRootNode->setVisible(true);
    }""",
        ),
        (
            "Request window redraw on VideoPresentOverlay::Stop under embedded host",
            """void KRMovie::VideoPresentOverlay::Stop() {
    if(m_pSprite)
        m_pSprite->setVisible(false);
    TVPMoviePlayer::Stop();
}""",
            """void KRMovie::VideoPresentOverlay::Stop() {
    if(m_pSprite)
        m_pSprite->setVisible(false);
    TVPMoviePlayer::Stop();
    if(TVPGetEmbeddedSessionHost()) {
        auto wit = s_embeddedOverlayWin.find(this);
        if(wit != s_embeddedOverlayWin.end() && wit->second) {
            wit->second->RequestUpdate();
        }
    }
}""",
        ),
        (
            "Track owner window in MoviePlayerOverlay and log BuildGraph/OnPlayEvent",
            """MoviePlayerOverlay::~MoviePlayerOverlay() {
    assert(std::this_thread::get_id() == TVPMainThreadID);
    delete m_pPlayer;
    m_pPlayer = nullptr;
}

void MoviePlayerOverlay::SetWindow(tTJSNI_Window *window) {
    ClearNode();
    m_pOwnerWindow = window;""",
            """MoviePlayerOverlay::~MoviePlayerOverlay() {
    assert(std::this_thread::get_id() == TVPMainThreadID);
    s_embeddedOverlayWin.erase(this);
    delete m_pPlayer;
    m_pPlayer = nullptr;
}

void MoviePlayerOverlay::SetWindow(tTJSNI_Window *window) {
    ClearNode();
    m_pOwnerWindow = window;
    s_embeddedOverlayWin[this] = window;
    spdlog::info("SHINKI_EMU_KRKR_DBG MoviePlayerOverlay::SetWindow win={}", static_cast<const void *>(window));""",
        ),
        (
            "Log MoviePlayerOverlay::BuildGraph and OnPlayEvent",
            """void MoviePlayerOverlay::BuildGraph(tTJSNI_VideoOverlay *callbackwin,
                                    IStream *stream, const tjs_char *streamname,
                                    const tjs_char *type, uint64_t size) {
    m_pCallbackWin = callbackwin;
    m_pPlayer->SetCallback([this](auto &&PH1, auto &&PH2) {
        OnPlayEvent(std::forward<decltype(PH1)>(PH1),
                    std::forward<decltype(PH2)>(PH2));
    });
    m_pPlayer->OpenFromStream(stream, streamname, type, size);
}""",
            """void MoviePlayerOverlay::BuildGraph(tTJSNI_VideoOverlay *callbackwin,
                                    IStream *stream, const tjs_char *streamname,
                                    const tjs_char *type, uint64_t size) {
    spdlog::info("SHINKI_EMU_KRKR_DBG MoviePlayerOverlay::BuildGraph size={}", size);
    m_pCallbackWin = callbackwin;
    m_pPlayer->SetCallback([this](auto &&PH1, auto &&PH2) {
        OnPlayEvent(std::forward<decltype(PH1)>(PH1),
                    std::forward<decltype(PH2)>(PH2));
    });
    m_pPlayer->OpenFromStream(stream, streamname, type, size);
}""",
        ),
        (
            "Log MoviePlayerOverlay::OnPlayEvent",
            """void MoviePlayerOverlay::OnPlayEvent(KRMovieEvent msg, void *p) {
    if(msg == KRMovieEvent::Ended) {""",
            """void MoviePlayerOverlay::OnPlayEvent(KRMovieEvent msg, void *p) {
    spdlog::info("SHINKI_EMU_KRKR_DBG MoviePlayerOverlay::OnPlayEvent msg={}", static_cast<int>(msg));
    if(msg == KRMovieEvent::Ended) {""",
        ),
    ],
)

# 6. ThreadImpl.cpp:
#    - Log ANY worker thread exception immediately instead of silently hiding it until teardown!
patch_one(
    "cpp/core/utils/impl/ThreadImpl.cpp",
    [
        (
            "Include spdlog",
            """#include <thread>
#include "tjsError.h\"""",
            """#include <thread>
#include "tjsError.h"
#include <spdlog/spdlog.h>""",
        ),
        (
            "Log background worker thread exceptions immediately",
            """    try {
        if(!_this->Terminated) _this->Execute();
    } catch(const TJS::eTJSSilent &) {
        _this->Terminated = true;
    } catch(...) {
        _this->Terminated = true;
        TVPRecordWorkerFailure(std::current_exception());
    }
    try { TVPOnThreadExited(); }
    catch(...) { TVPRecordWorkerFailure(std::current_exception()); }""",
            """    try {
        if(!_this->Terminated) _this->Execute();
    } catch(const TJS::eTJSSilent &) {
        _this->Terminated = true;
    } catch(const TJS::eTJS &e) {
        _this->Terminated = true;
        spdlog::error("SHINKI_EMU_KRKR_WORKER_EXCEPTION tjs={}", e.getMessage().AsStdString());
        TVPRecordWorkerFailure(std::current_exception());
    } catch(const std::exception &e) {
        _this->Terminated = true;
        spdlog::error("SHINKI_EMU_KRKR_WORKER_EXCEPTION std={}", e.what());
        TVPRecordWorkerFailure(std::current_exception());
    } catch(...) {
        _this->Terminated = true;
        spdlog::error("SHINKI_EMU_KRKR_WORKER_EXCEPTION unknown");
        TVPRecordWorkerFailure(std::current_exception());
    }
    try { TVPOnThreadExited(); }
    catch(const std::exception &e) {
        spdlog::error("SHINKI_EMU_KRKR_WORKER_EXIT_EXCEPTION std={}", e.what());
        TVPRecordWorkerFailure(std::current_exception());
    } catch(...) {
        spdlog::error("SHINKI_EMU_KRKR_WORKER_EXIT_EXCEPTION unknown");
        TVPRecordWorkerFailure(std::current_exception());
    }""",
        ),
    ],
)

# 7. WaveMixer.cpp:
#    - Guard null/empty OpenAL device list + fix NUL stride in Init() and log SHINKI_EMU_KRKR_AUDIO_INIT.
#    - Null-guard TVPAudioRenderer in ~tTVPSoundBuffer().
#    - Warn instead of throwing in TVPReleaseAudioRenderer() if any stream remained open, preventing session poison.
patch_one(
    "cpp/core/sound/win32/WaveMixer.cpp",
    [
        (
            "Include spdlog",
            """#include "tjsCommHead.h"
#include <stdexcept>""",
            """#include "tjsCommHead.h"
#include <stdexcept>
#include <spdlog/spdlog.h>""",
        ),
        (
            "Null-guard TVPAudioRenderer in ~tTVPSoundBuffer",
            """tTVPSoundBuffer::~tTVPSoundBuffer() {
    tTVPSoundBuffer::Stop();
    TVPAudioRenderer->ReleaseStream(this);
    DestroyTVPAudioConverter(_cvt);
}""",
            """tTVPSoundBuffer::~tTVPSoundBuffer() {
    tTVPSoundBuffer::Stop();
    if(TVPAudioRenderer) TVPAudioRenderer->ReleaseStream(this);
    DestroyTVPAudioConverter(_cvt);
}""",
        ),
        (
            "Guard empty OpenAL device enumeration and log Init result",
            """    bool Init() override {
        ALboolean enumeration =
            alcIsExtensionPresent(nullptr, "ALC_ENUMERATION_EXT");
        if(enumeration == AL_FALSE) {
            // enumeration not supported
            _device = alcOpenDevice(nullptr);
        } else {
            // enumeration supported
            const ALCchar *devices =
                alcGetString(nullptr, ALC_DEVICE_SPECIFIER);
            std::vector<std::string> alldev;
            ttstr log(TJS_W("(info) Sound Driver/Device found : "));
            while(*devices) {
                TVPAddImportantLog(log + devices);
                alldev.emplace_back(devices);
                devices += alldev.back().length();
            }
            _device = alcOpenDevice(alldev[0].c_str());
        }
        if(!_device)
            return false;

        _context = alcCreateContext(_device, nullptr);
        alcMakeContextCurrent(_context);

        return true;
    }""",
            """    bool Init() override {
        ALboolean enumeration =
            alcIsExtensionPresent(nullptr, "ALC_ENUMERATION_EXT");
        size_t devCount = 0;
        if(enumeration == AL_FALSE) {
            // enumeration not supported
            _device = alcOpenDevice(nullptr);
        } else {
            // enumeration supported
            const ALCchar *devices =
                alcGetString(nullptr, ALC_DEVICE_SPECIFIER);
            std::vector<std::string> alldev;
            ttstr log(TJS_W("(info) Sound Driver/Device found : "));
            if(devices) {
                while(*devices) {
                    TVPAddImportantLog(log + devices);
                    alldev.emplace_back(devices);
                    devices += alldev.back().length() + 1;
                }
            }
            devCount = alldev.size();
            _device = alldev.empty() ? alcOpenDevice(nullptr) : alcOpenDevice(alldev[0].c_str());
        }
        if(!_device) {
            spdlog::error("SHINKI_EMU_KRKR_AUDIO_INIT FAILED enum={} devCount={}", enumeration != AL_FALSE, devCount);
            return false;
        }

        _context = alcCreateContext(_device, nullptr);
        alcMakeContextCurrent(_context);
        spdlog::info("SHINKI_EMU_KRKR_AUDIO_INIT OK enum={} devCount={} ctx={}",
            enumeration != AL_FALSE, devCount, static_cast<const void *>(_context));

        return _context != nullptr;
    }""",
        ),
        (
            "Avoid poisoning session when releasing audio renderer with lingering streams",
            """void TVPReleaseAudioRenderer() {
    if(!TVPAudioRenderer) return;
    if(TVPAudioRenderer->HasStreams()) throw std::runtime_error("KrKr2 audio renderer still owns streams");
    delete TVPAudioRenderer;
    TVPAudioRenderer = nullptr;
}""",
            """void TVPReleaseAudioRenderer() {
    if(!TVPAudioRenderer) return;
    if(TVPAudioRenderer->HasStreams()) {
        spdlog::warn("SHINKI_EMU_KRKR_AUDIO_RELEASE_LEAKED_STREAMS releasing renderer safely");
    }
    delete TVPAudioRenderer;
    TVPAudioRenderer = nullptr;
}""",
        ),
    ],
)

# 8. WaveIntf.cpp:
#    - Log first 10 TVPCreateWaveDecoder calls + any format lookup failure.
patch_one(
    "cpp/core/sound/WaveIntf.cpp",
    [
        (
            "Include spdlog",
            """#include "tjsCommHead.h"

#include <algorithm>""",
            """#include "tjsCommHead.h"
#include <spdlog/spdlog.h>

#include <algorithm>""",
        ),
        (
            "Log TVPCreateWaveDecoder calls and failures",
            """    for(; i >= 0; i--) {
        tTVPWaveDecoder *decoder;
        decoder = TVPWaveDecoderManager.Creators[i]->Create(storagename, ext);
        if(decoder)
            return decoder;
    }

    TVPThrowExceptionMessage(TVPUnknownWaveFormat, storagename);""",
            """    for(; i >= 0; i--) {
        tTVPWaveDecoder *decoder;
        decoder = TVPWaveDecoderManager.Creators[i]->Create(storagename, ext);
        if(decoder) {
            static int s_waveDecLog = 0;
            if(s_waveDecLog < 10) {
                ++s_waveDecLog;
                spdlog::info("SHINKI_EMU_KRKR_DBG WaveDecoder #{} OK storage={} ext={} creatorIdx={}",
                    s_waveDecLog, storagename.AsStdString(), ext.AsStdString(), i);
            }
            return decoder;
        }
    }

    spdlog::error("SHINKI_EMU_KRKR_DBG WaveDecoder UNKNOWN storage={} ext={} creators={}",
        storagename.AsStdString(), ext.AsStdString(), TVPWaveDecoderManager.Creators.size());
    TVPThrowExceptionMessage(TVPUnknownWaveFormat, storagename);""",
        ),
    ],
)

# 9. ScriptMgnIntf.cpp:
#    - Register both KAGParser and KAGParserEx (matching upstream aa5398d6).
#    - Log patch.tjs / startup.tjs / AfterStartup.tjs execution & errors.
#    - Log unhandled TJS exceptions before System.exceptionHandler can swallow them.
patch_one(
    "cpp/core/base/ScriptMgnIntf.cpp",
    [
        (
            "Register both KAGParser and KAGParserEx classes with proper AddRef",
            """    /* KAG special support */
    registerObject(TJS_W("KAGParser"), TVPCreateNativeClass_KAGParser());""",
            """    /* KAG special support */
    iTJSDispatch2 *kagparserclass = TVPCreateNativeClass_KAGParser();
    registerObject(TJS_W("KAGParser"), kagparserclass);
    kagparserclass->AddRef();
    registerObject(TJS_W("KAGParserEx"), kagparserclass);""",
        ),
        (
            "Log patch.tjs execution and errors",
            """        ttstr patch = TVPGetAppPath() + "patch.tjs";
        if(TVPIsExistentStorageNoSearch(patch))
            TVPExecuteStorage(patch);""",
            """        ttstr patch = TVPGetAppPath() + "patch.tjs";
        const bool hasPatch = TVPIsExistentStorageNoSearch(patch);
        spdlog::info("SHINKI_EMU_KRKR_DBG patch.tjs exists={} path={}", hasPatch, patch.AsStdString());
        if(hasPatch)
            TVPExecuteStorage(patch);""",
        ),
        (
            "Log patch.tjs error before modal",
            """    if(!strPatchError.IsEmpty()) {
        ttstr msg =""",
            """    if(!strPatchError.IsEmpty()) {
        spdlog::error("SHINKI_EMU_KRKR_DBG patch.tjs error={}", strPatchError.AsStdString());
        ttstr msg =""",
        ),
        (
            "Log startup.tjs fallback and AfterStartup.tjs",
            """        } catch(...) {
            if(!TVPIsExistentStorage(TJS_W("system/Initialize.tjs"))) {
                throw;
            }
        }
        if(!TVPStartupSuccess) {
            // try direct execute initialize.tjs to compatible for
            // some patch
            TVPExecuteStorage(TJS_W("system/Initialize.tjs"));
            TVPStartupSuccess = true;
        }
        spdlog::info("Startup script ended.");
        try {
            ttstr patch = TVPGetAppPath() + "AfterStartup.tjs";
            if(TVPIsExistentStorageNoSearch(patch))
                TVPExecuteStorage(patch);
        } catch(...) {
        }""",
            """        } catch(const TJS::eTJSScriptError &ex) {
            spdlog::warn("SHINKI_EMU_KRKR_DBG startup.tjs threw scriptErr={} trace={}",
                ex.getMessage().AsStdString(), ex.GetTrace().AsStdString());
            if(!TVPIsExistentStorage(TJS_W("system/Initialize.tjs"))) {
                throw;
            }
        } catch(const TJS::eTJS &ex) {
            spdlog::warn("SHINKI_EMU_KRKR_DBG startup.tjs threw tjs={}",
                ex.getMessage().AsStdString());
            if(!TVPIsExistentStorage(TJS_W("system/Initialize.tjs"))) {
                throw;
            }
        } catch(...) {
            spdlog::warn("SHINKI_EMU_KRKR_DBG startup.tjs threw; checking system/Initialize.tjs fallback");
            if(!TVPIsExistentStorage(TJS_W("system/Initialize.tjs"))) {
                throw;
            }
        }
        if(!TVPStartupSuccess) {
            // try direct execute initialize.tjs to compatible for
            // some patch
            spdlog::info("SHINKI_EMU_KRKR_DBG executing fallback system/Initialize.tjs");
            TVPExecuteStorage(TJS_W("system/Initialize.tjs"));
            TVPStartupSuccess = true;
        }
        spdlog::info("Startup script ended.");
        try {
            ttstr patch = TVPGetAppPath() + "AfterStartup.tjs";
            const bool hasAfter = TVPIsExistentStorageNoSearch(patch);
            spdlog::info("SHINKI_EMU_KRKR_DBG AfterStartup.tjs exists={}", hasAfter);
            if(hasAfter)
                TVPExecuteStorage(patch);
        } catch(...) {
            spdlog::warn("SHINKI_EMU_KRKR_DBG AfterStartup.tjs threw");
        }""",
        ),
        (
            "Log eTJSScriptException before System.exceptionHandler",
            """bool TVPProcessUnhandledException(eTJSScriptException &e) {
    bool result;""",
            """bool TVPProcessUnhandledException(eTJSScriptException &e) {
    static int s_uex1 = 0;
    if(s_uex1 < 24) {
        ++s_uex1;
        spdlog::warn("SHINKI_EMU_KRKR_DBG UnhandledExc[ScriptExc] #{} msg={} trace={}",
            s_uex1, e.getMessage().AsStdString(), e.GetTrace().AsStdString());
    }
    bool result;""",
        ),
        (
            "Log eTJSScriptError before System.exceptionHandler",
            """bool TVPProcessUnhandledException(eTJSScriptError &e) {
    bool result;""",
            """bool TVPProcessUnhandledException(eTJSScriptError &e) {
    static int s_uex2 = 0;
    if(s_uex2 < 24) {
        ++s_uex2;
        spdlog::warn("SHINKI_EMU_KRKR_DBG UnhandledExc[ScriptErr] #{} msg={} trace={}",
            s_uex2, e.getMessage().AsStdString(), e.GetTrace().AsStdString());
    }
    bool result;""",
        ),
        (
            "Log eTJS before System.exceptionHandler",
            """bool TVPProcessUnhandledException(eTJS &e) {
    bool result;""",
            """bool TVPProcessUnhandledException(eTJS &e) {
    static int s_uex3 = 0;
    if(s_uex3 < 24) {
        ++s_uex3;
        spdlog::warn("SHINKI_EMU_KRKR_DBG UnhandledExc[eTJS] #{} msg={}",
            s_uex3, e.getMessage().AsStdString());
    }
    bool result;""",
        ),
    ],
)

# 10. Application.cpp:
#     - Log every ShowException() text (with full TJS trace) and silent aborts.
patch_one(
    "cpp/core/environ/Application.cpp",
    [
        (
            "Include spdlog",
            """#include "tjsCommHead.h"

#include <algorithm>""",
            """#include "tjsCommHead.h"
#include <spdlog/spdlog.h>

#include <algorithm>""",
        ),
        (
            "Log ShowException text",
            """void tTVPApplication::ShowException(const ttstr &e) {
    TVPShowSimpleMessageBox(e, TVPGetErrorDialogTitle());""",
            """void tTVPApplication::ShowException(const ttstr &e) {
    spdlog::error("SHINKI_EMU_KRKR_APP_EXCEPTION {}", e.AsStdString());
    TVPShowSimpleMessageBox(e, TVPGetErrorDialogTitle());""",
        ),
        (
            "Log silent abort in StartApplication",
            """    } catch(const EAbort &) {
    } catch(const TJS::eTJSSilent &) {
        return false;
        // nothing to do""",
            """    } catch(const EAbort &) {
        spdlog::warn("SHINKI_EMU_KRKR_DBG StartApplication caught EAbort");
    } catch(const TJS::eTJSSilent &) {
        spdlog::warn("SHINKI_EMU_KRKR_DBG StartApplication caught eTJSSilent");
        return false;
        // nothing to do""",
        ),
    ],
)

# 11. MainScene.cpp:
#     - Skip built-in cocos2d _gameMenu overlay in embedded Shinki mode + null-guard toggles.
#     - Use pWin->SetVisible(true) (capital S) in doStartup() so _currentWindowLayer is guaranteed set.
#     - Log doStartup completion and first 8 pointer button events.
patch_one(
    "cpp/core/environ/cocos2d/MainScene.cpp",
    [
        (
            "Skip _gameMenu in KRKR2_SHINKI_EMU mode",
            """    GLubyte handlerOpacity =
        pGlobalCfgMgr->GetValue<float>("menu_handler_opa", 0.15f) * 255;
    _gameMenu = TVPGameMainMenu::create(handlerOpacity);
    GameNode->addChild(_gameMenu, GAME_MENU_ORDER);
    _gameMenu->shrinkWithTime(1);""",
            """#if !defined(KRKR2_SHINKI_EMU)
    GLubyte handlerOpacity =
        pGlobalCfgMgr->GetValue<float>("menu_handler_opa", 0.15f) * 255;
    _gameMenu = TVPGameMainMenu::create(handlerOpacity);
    GameNode->addChild(_gameMenu, GAME_MENU_ORDER);
    _gameMenu->shrinkWithTime(1);
#endif""",
        ),
        (
            "Activate windows oldest-to-newest in doStartup so newest window owns _currentWindowLayer",
            """    TVPWindowLayer *pWin = TVPWindowLayer::_lastWindowLayer;
    while(pWin) {
        pWin->setVisible(true);
        pWin = pWin->_prevWindow;
    }""",
            """    auto activateOldestFirst = [](auto &&self, TVPWindowLayer *w) -> void {
        if(!w) return;
        self(self, w->_prevWindow);
        w->SetVisible(true);
    };
    activateOldestFirst(activateOldestFirst, TVPWindowLayer::_lastWindowLayer);
    spdlog::info("SHINKI_EMU_KRKR_DBG doStartup done activeWin={} lastWinLayer={}",
        static_cast<const void *>(TVPWindowLayer::TVPGetActiveWindow()),
        static_cast<const void *>(TVPWindowLayer::_lastWindowLayer));""",
        ),
        (
            "Null-guard _gameMenu hide",
            """            _gameMenu->setVisible(false);""",
            """            if(_gameMenu)
                _gameMenu->setVisible(false);""",
        ),
        (
            "Null-guard _gameMenu show",
            """            _gameMenu->setVisible(true);""",
            """            if(_gameMenu)
                _gameMenu->setVisible(true);""",
        ),
        (
            "Log first 32 pointer button events",
            """void TVPDispatchWindowPointerButton(int button, bool pressed, float x, float y, bool cancelled) {
    if(button < mbLeft || button > mbX2) return;
    auto window = TVPWindowLayer::TVPGetActiveWindow();""",
            """void TVPDispatchWindowPointerButton(int button, bool pressed, float x, float y, bool cancelled) {
    if(button < mbLeft || button > mbX2) return;
    auto window = TVPWindowLayer::TVPGetActiveWindow();
    static int s_ptrLog = 0;
    if(s_ptrLog < 32) {
        ++s_ptrLog;
        spdlog::info("SHINKI_EMU_KRKR_DBG PointerBtn #{} btn={} pressed={} x={:.1f} y={:.1f} cancel={} activeWin={}",
            s_ptrLog, button, pressed, x, y, cancelled, static_cast<const void *>(window));
    }""",
        ),
    ],
)

# 12. TVPWindow.cpp:
#     - Skip redundant cocos2d DrawSprite GL texture upload in embedded host mode.
patch_one(
    "cpp/core/environ/impl/TVPWindow.cpp",
    [
        (
            "Skip redundant cocos2d DrawSprite upload under embedded host",
            """    if(const auto host = TVPGetEmbeddedSessionHost())
        host->frame_ready(host->context, tjsNativeInstance, tex, LayerWidth, LayerHeight);""",
            """    if(const auto host = TVPGetEmbeddedSessionHost()) {
        host->frame_ready(host->context, tjsNativeInstance, tex, LayerWidth, LayerHeight);
        return;
    }""",
        ),
    ],
)

# 13. NativeSession.cpp:
#     - Switch embedded iOS renderer to krkr2's built-in NEON software renderer ("software").
#     - Mark changed_ immediately when frame_changed fires with a bound texture; log first 4 ready() binds.
#     - Add 4-point lightweight heartbeat at 2s / 5s / 10s / 20s in advance().
#     - Clear TJSExecutionCancelled BEFORE TVPSystemUninit(), run Cocos2d unschedule/clear_scene
#       BEFORE TVPReleaseAudioRenderer(), and log exact TJS/std exception messages on shutdown errors.
patch_one(
    "shinki/native/NativeSession.cpp",
    [
        (
            "Include tjsError.h and heartbeat state",
            """#include "tjs2/tjsExecutionControl.h"
#include <spdlog/spdlog.h>""",
            """#include "tjs2/tjsExecutionControl.h"
#include "tjs2/tjsError.h"
#include <spdlog/spdlog.h>""",
        ),
        (
            "Select built-in software renderer for CPU->Metal presentation",
            """NativeSession::NativeSession(const ShinkiKrkrBootOptions &options)
    : callbacks_(options.callbacks),
      host_{this, "opengl", changed, ready, exit, fullscreen, caption} {}""",
            """static std::uint64_t s_hbTicks = 0;
static std::uint64_t s_hbElapsedNs = 0;
static int s_hbStage = 0;

NativeSession::NativeSession(const ShinkiKrkrBootOptions &options)
    : callbacks_(options.callbacks),
      host_{this, "software", changed, ready, exit, fullscreen, caption} {}""",
        ),
        (
            "Propagate frame_changed directly when texture is already bound and log ready() texture binds",
            """void NativeSession::changed(void *context, tTJSNI_BaseWindow *window) {
    auto &self = *static_cast<NativeSession *>(context);
    if(!self.window_ || self.window_ == window) self.dirty_ = true;
}
void NativeSession::ready(void *context, tTJSNI_BaseWindow *window, iTVPTexture2D *texture,
                          unsigned int width, unsigned int height) {
    auto &self = *static_cast<NativeSession *>(context);
    // Follow the original active game window, not the Cocos selector or UI.
    if(auto active = TVPGetCurrentWindowNative(); active && window != active) return;
    if(self.texture_ != texture) {
        texture->AddRef();
        if(self.texture_) self.texture_->Release();
        self.texture_ = texture;
        self.dirty_ = true;
    }""",
            """void NativeSession::changed(void *context, tTJSNI_BaseWindow *window) {
    auto &self = *static_cast<NativeSession *>(context);
    if(!self.window_ || self.window_ == window) {
        self.dirty_ = true;
        if(self.texture_) self.changed_ = true;
    }
}
void NativeSession::ready(void *context, tTJSNI_BaseWindow *window, iTVPTexture2D *texture,
                          unsigned int width, unsigned int height) {
    auto &self = *static_cast<NativeSession *>(context);
    // Follow the original active game window, not the Cocos selector or UI.
    if(auto active = TVPGetCurrentWindowNative(); active && window != active) return;
    if(self.texture_ != texture) {
        texture->AddRef();
        if(self.texture_) self.texture_->Release();
        self.texture_ = texture;
        self.dirty_ = true;
        static int s_readyBindLog = 0;
        if(s_readyBindLog < 6) {
            ++s_readyBindLog;
            spdlog::info("SHINKI_EMU_KRKR_DBG NativeSession::ready bind #{} tex={} logical={}x{} texSize={}x{}",
                s_readyBindLog, static_cast<const void *>(texture), width, height,
                texture->GetWidth(), texture->GetHeight());
        }
    }""",
        ),
        (
            "Raise initial canvas boot timeout from 5s to 30s for large multi-XP3 titles and log elapsed time on timeout",
            """        if(now - started - (waiting - initial_wait) >= std::chrono::seconds(5))
            throw std::runtime_error("SHINKI_EMU_KRKR_NATIVE_GAME_CANVAS_TIMEOUT");""",
            """        const auto boot_elapsed = now - started - (waiting - initial_wait);
        if(boot_elapsed >= std::chrono::seconds(30)) {
            const auto elapsed_ms = std::chrono::duration_cast<std::chrono::milliseconds>(boot_elapsed).count();
            spdlog::error("SHINKI_EMU_KRKR_NATIVE_GAME_CANVAS_TIMEOUT elapsed_ms={}", elapsed_ms);
            throw std::runtime_error("SHINKI_EMU_KRKR_NATIVE_GAME_CANVAS_TIMEOUT");
        }""",
        ),
        (
            "Allow software renderer, reset heartbeat, and log active RenderManager name",
            """    if(TVPGetRenderManager()->IsSoftware()) throw std::runtime_error("SHINKI_EMU_KRKR_NATIVE_GPU_REQUIRED");
    const auto info = frame_info();
    spdlog::info("SHINKI_EMU_KRKR_NATIVE_READY raster={}x{} stage={}x{} stride={} focused={} renderer={}",
        info.width, info.height, info.logical_width, info.logical_height, info.stride,
        ::Application->GetActivating(), reinterpret_cast<const char *>(glGetString(GL_RENDERER)));""",
            """    s_hbTicks = 0;
    s_hbElapsedNs = 0;
    s_hbStage = 0;
    const auto info = frame_info();
    const char *rm_name = TVPGetRenderManager()->GetName();
    spdlog::info("SHINKI_EMU_KRKR_NATIVE_READY raster={}x{} stage={}x{} stride={} focused={} renderer={}",
        info.width, info.height, info.logical_width, info.logical_height, info.stride,
        ::Application->GetActivating(), rm_name ? rm_name : "unknown");""",
        ),
        (
            "Add 4-point lightweight heartbeat in NativeSession::advance()",
            """    ShinkiKrkrAdvanceResult result{};
    result.state = exited_ ? 2 : 0;
    result.exit_code = exit_code_;
    result.reset_clock = input_.take_reset_clock();
    result.frame_changed = changed_ && !exited_;
    return result;""",
            """    ++s_hbTicks;
    s_hbElapsedNs += elapsed;
    static constexpr std::uint64_t kHbTargetsNs[4] = {
        2000000000ULL, 5000000000ULL, 10000000000ULL, 20000000000ULL
    };
    if(s_hbStage < 4 && s_hbElapsedNs >= kHbTargetsNs[s_hbStage]) {
        ++s_hbStage;
        unsigned int drawCount = 0;
        std::uint64_t vmemBytes = 0;
        if(auto rm = TVPGetRenderManager()) rm->GetRenderStat(drawCount, vmemBytes);
        spdlog::info(
            "SHINKI_EMU_KRKR_HEARTBEAT t={:.1f}s ticks={} activeWin={} winCount={} drawCount={} vmemKB={} dirty={} changed={} suspended={}",
            static_cast<double>(s_hbElapsedNs) / 1e9,
            s_hbTicks,
            static_cast<const void *>(TVPGetCurrentWindowNative()),
            TVPGetWindowCount(),
            drawCount,
            vmemBytes >> 10,
            dirty_,
            changed_,
            input_.suspended());
    }
    ShinkiKrkrAdvanceResult result{};
    result.state = exited_ ? 2 : 0;
    result.exit_code = exit_code_;
    result.reset_clock = input_.take_reset_clock();
    result.frame_changed = changed_ && !exited_;
    return result;""",
        ),
        (
            "Fix shutdown ordering (clear Cocos2d scene before releasing audio) and log exact TJS/std exceptions",
            """    std::exception_ptr failure;
    const auto cleanup = [&](auto &&call) {
        try { call(); } catch(...) { if(!failure) failure = std::current_exception(); }
    };
    if(texture_) { cleanup([&] { texture_->Release(); }); texture_ = nullptr; }
    if(installed_ && !TVPSystemUninitCalled) cleanup([] { TVPSystemUninit(); });
    if(installed_) cleanup([] { delete Application; Application = nullptr; });
    cleanup([] { TVPReleaseAudioRenderer(); });
    if(launched_) {
        auto director = cocos2d::Director::getInstance();
        cleanup([&] { director->getScheduler()->unscheduleAll(); });
        cleanup([&] {
            if(auto scene = director->getRunningScene()) scene->removeAllChildrenWithCleanup(true);
        });
        cleanup([] { TVPUninitUIExtension(); });
        cleanup([] { cocos2d::PoolManager::getInstance()->getCurrentPool()->clear(); });
        cleanup([] { iTVPTexture2D::RecycleProcess(); });
        cleanup([] { TVPReleaseRenderManagers(); });
    }
    if(launched_) cleanup([] {
        auto director = cocos2d::Director::getInstance();
        director->end();
        director->mainLoop(0);
    });
    app_.reset();
    modal_.reset();
    TJS::TJSExecutionCancelled = nullptr;
    TJS::TJSExecutionCancellationContext = nullptr;""",
            """    // Disable TJS execution cancellation before uninit so script finalizers
    // can release WaveSoundBuffer streams and native objects cleanly.
    TJS::TJSExecutionCancelled = nullptr;
    TJS::TJSExecutionCancellationContext = nullptr;
    std::exception_ptr failure;
    const auto cleanup = [&](const char *step, auto &&call) {
        try {
            call();
        } catch(const TJS::eTJS &ex) {
            spdlog::error("SHINKI_EMU_KRKR_NATIVE_SHUTDOWN_FAILED step={} tjs={}", step, ex.getMessage().AsStdString());
            if(!failure) failure = std::current_exception();
        } catch(const std::exception &ex) {
            spdlog::error("SHINKI_EMU_KRKR_NATIVE_SHUTDOWN_FAILED step={} err={}", step, ex.what());
            if(!failure) failure = std::current_exception();
        } catch(...) {
            spdlog::error("SHINKI_EMU_KRKR_NATIVE_SHUTDOWN_FAILED step={} err=unknown", step);
            if(!failure) failure = std::current_exception();
        }
    };
    if(texture_) { cleanup("texture_release", [&] { texture_->Release(); }); texture_ = nullptr; }
    if(installed_ && !TVPSystemUninitCalled) cleanup("system_uninit", [] { TVPSystemUninit(); });
    if(installed_) cleanup("delete_application", [] { delete Application; Application = nullptr; });
    if(launched_) {
        auto director = cocos2d::Director::getInstance();
        cleanup("unschedule_all", [&] { director->getScheduler()->unscheduleAll(); });
        cleanup("clear_scene", [&] {
            if(auto scene = director->getRunningScene()) scene->removeAllChildrenWithCleanup(true);
        });
    }
    cleanup("release_audio", [] { TVPReleaseAudioRenderer(); });
    if(launched_) {
        cleanup("uninit_ui_ext", [] { TVPUninitUIExtension(); });
        cleanup("clear_pool", [] { cocos2d::PoolManager::getInstance()->getCurrentPool()->clear(); });
        cleanup("recycle_textures", [] { iTVPTexture2D::RecycleProcess(); });
        cleanup("release_render_managers", [] { TVPReleaseRenderManagers(); });
    }
    if(launched_) cleanup("director_end", [] {
        auto director = cocos2d::Director::getInstance();
        director->end();
        director->mainLoop(0);
    });
    app_.reset();
    modal_.reset();""",
        ),
    ],
)

# 14. StorageIntf.cpp:
#     - Add cached recursive nested auto-path scan (upstream 2468785842/krkr2 commit 2ce305f9).
patch_one(
    "cpp/core/base/StorageIntf.cpp",
    [
        (
            "Include filesystem and map for cached nested auto-path entries",
            """#include <algorithm>
#include <stdexcept>
#include <memory>""",
            """#include <algorithm>
#include <filesystem>
#include <map>
#include <stdexcept>
#include <memory>""",
        ),
        (
            "Add TVPAddNestedAutoPathEntries helper before TVPRebuildAutoPathTable",
            """static tjs_uint TVPRebuildAutoPathTable() {""",
            """struct tTVPNestedAutoPathEntry {
    std::string name;
    std::string uri;
};

static std::map<std::string, std::vector<tTVPNestedAutoPathEntry>>
    TVPNestedAutoPathCache;

static tjs_uint TVPAddNestedAutoPathEntries(const ttstr &path) {
    ttstr local = path;
    try {
        TVPGetLocalName(local);
    } catch(...) {
        return 0;
    }
    std::error_code ec;
    const auto root = std::filesystem::path(local.AsStdString());
    if(!std::filesystem::is_directory(root, ec))
        return 0;

    const std::string base = path.AsStdString();
    auto cached = TVPNestedAutoPathCache.find(base);
    if(cached == TVPNestedAutoPathCache.end()) {
        std::vector<tTVPNestedAutoPathEntry> entries;
        for(auto it = std::filesystem::recursive_directory_iterator(root, ec);
            !ec && it != std::filesystem::recursive_directory_iterator();
            it.increment(ec)) {
            if(!it->is_regular_file(ec))
                continue;
            std::string name = it->path().filename().string();
            for(char &ch : name) {
                if(ch >= 'A' && ch <= 'Z')
                    ch += 'a' - 'A';
            }
            const std::string folder = it->path()
                                           .parent_path()
                                           .lexically_relative(root)
                                           .generic_string();
            std::string uri = base;
            if(!folder.empty() && folder != ".")
                uri += folder + "/";
            entries.push_back({ std::move(name), std::move(uri) });
        }
        cached = TVPNestedAutoPathCache.emplace(base, std::move(entries)).first;
    }

    for(const auto &entry : cached->second)
        TVPAutoPathTable.Add(ttstr(entry.name.c_str()),
                             ttstr(entry.uri.c_str()));
    return (tjs_uint)cached->second.size();
}

static tjs_uint TVPRebuildAutoPathTable() {""",
        ),
        (
            "Invoke TVPAddNestedAutoPathEntries inside normal folder branch",
            """            TVPStorageMediaManager.GetListAt(path, &lister);
            for(auto &i : lister.list) {
                TVPAutoPathTable.Add(i, path);
                count++;
            }
        }""",
            """            TVPStorageMediaManager.GetListAt(path, &lister);
            for(auto &i : lister.list) {
                TVPAutoPathTable.Add(i, path);
                count++;
            }
            count += TVPAddNestedAutoPathEntries(path);
        }""",
        ),
    ],
)

# 15. tjsDictionary.cpp:
#     - Log Dictionary.loadStruct non-KBAD100 failures (filename, size, 8-byte hex magic) for universal diagnostics.
patch_one(
    "cpp/core/tjs2/tjsDictionary.cpp",
    [
        (
            "Include spdlog in tjsDictionary.cpp",
            """#include "tjsBinarySerializer.h"
#include "tjsDebug.h\"""",
            """#include "tjsBinarySerializer.h"
#include "tjsDebug.h"
#include <spdlog/spdlog.h>""",
        ),
        (
            "Log Dictionary.loadStruct non-KBAD100 failures with magic bytes",
            """            bool isbin = false;
            try {
                tjs_uint64 streamlen = stream->GetSize();
                if(streamlen >= tTJSBinarySerializer::HEADER_LENGTH) {
                    tjs_uint8 header[tTJSBinarySerializer::HEADER_LENGTH];
                    stream->Read(header, tTJSBinarySerializer::HEADER_LENGTH);
                    if(tTJSBinarySerializer::IsBinary(header)) {""",
            """            bool isbin = false;
            tjs_uint64 dbgLen = 0;
            tjs_uint8 dbgHdr[tTJSBinarySerializer::HEADER_LENGTH] = {};
            try {
                tjs_uint64 streamlen = stream->GetSize();
                dbgLen = streamlen;
                if(streamlen >= tTJSBinarySerializer::HEADER_LENGTH) {
                    tjs_uint8 header[tTJSBinarySerializer::HEADER_LENGTH];
                    stream->Read(header, tTJSBinarySerializer::HEADER_LENGTH);
                    memcpy(dbgHdr, header, tTJSBinarySerializer::HEADER_LENGTH);
                    if(tTJSBinarySerializer::IsBinary(header)) {""",
        ),
        (
            "Emit SHINKI_EMU_KRKR_DBG Dict::loadStruct FAIL before returning TJS_E_INVALIDPARAM",
            """            delete stream;
            if(isbin)
                return TJS_S_OK;
            return TJS_E_INVALIDPARAM;""",
            """            delete stream;
            if(isbin)
                return TJS_S_OK;
            static int s_lsFailLog = 0;
            if(s_lsFailLog < 16) {
                ++s_lsFailLog;
                spdlog::warn(
                    "SHINKI_EMU_KRKR_DBG Dict::loadStruct FAIL #{} name={} len={} magic={:02x}{:02x}{:02x}{:02x}{:02x}{:02x}{:02x}{:02x}",
                    s_lsFailLog, name.AsStdString(), dbgLen,
                    dbgHdr[0], dbgHdr[1], dbgHdr[2], dbgHdr[3],
                    dbgHdr[4], dbgHdr[5], dbgHdr[6], dbgHdr[7]);
            }
            return TJS_E_INVALIDPARAM;""",
        ),
    ],
)

# 16. PSBFile.cpp:
#     - Enable PSB format version 4 (header + ExtraChunkN1..N4 + loadExtraResource are already implemented
#       in upstream 2468785842/krkr2, only the legacy version > 3 check remained).
#     - Guard zero extra-chunk offsets and out-of-bounds extra resource indices safely.
patch_one(
    "cpp/plugins/psbfile/PSBFile.cpp",
    [
        (
            "Allow PSB format version 4 (version <= 4)",
            """        if(_header.version < 1 || _header.version > 3) {
            G_PluginLog.critical("not support psb file format version > 3");
            return false;
        }""",
            """        if(_header.version < 1 || _header.version > 4) {
            G_PluginLog.critical("not support psb file format version > 4");
            return false;
        }""",
        ),
        (
            "Safely validate and load PSB v4 extra chunk tables",
            """        if(_header.version >= 4) {
            stream->SetPosition(_header.offsetExtraChunkOffsets);
            extraChunkOffsets = PSB::PSBArray(
                stream->ReadI8LE() -
                    static_cast<std::uint8_t>(PSB::PSBObjType::ArrayN1) + 1,
                stream);
            stream->SetPosition(_header.offsetExtraChunkLengths);
            extraChunkLengths = PSB::PSBArray(
                stream->ReadI8LE() -
                    static_cast<std::uint8_t>(PSB::PSBObjType::ArrayN1) + 1,
                stream);
            extraResources.clear();
            extraResources.reserve(extraChunkLengths.value.size());
        }""",
            """        if(_header.version >= 4) {
            extraResources.clear();
            if(_header.offsetExtraChunkOffsets != 0 &&
               _header.offsetExtraChunkLengths != 0) {
                seekChecked(stream, _header.offsetExtraChunkOffsets, 0);
                extraChunkOffsets = PSB::PSBArray(
                    stream->ReadI8LE() -
                        static_cast<std::uint8_t>(PSB::PSBObjType::ArrayN1) + 1,
                    stream);
                seekChecked(stream, _header.offsetExtraChunkLengths, 0);
                extraChunkLengths = PSB::PSBArray(
                    stream->ReadI8LE() -
                        static_cast<std::uint8_t>(PSB::PSBObjType::ArrayN1) + 1,
                    stream);
                extraResources.reserve(extraChunkLengths.value.size());
            }
        }""",
        ),
        (
            "Bounds-check extra resource index in loadExtraResource",
            """        auto index = static_cast<int>(res.index.value());
        auto offset = extraChunkOffsets[index];
        auto length = extraChunkLengths[index];""",
            """        auto index = static_cast<int>(res.index.value());
        if(index < 0 ||
           static_cast<std::size_t>(index) >= extraChunkOffsets.value.size() ||
           static_cast<std::size_t>(index) >= extraChunkLengths.value.size()) {
            throw std::runtime_error("Extra Resource Index out of bounds");
        }
        auto offset = extraChunkOffsets[index];
        auto length = extraChunkLengths[index];""",
        ),
    ],
)

# 17. PSBValue.h:
#     - Allow valid empty PSB arrays (count == 0 with entryLength 0..4, common in PSB v4 extra chunks).
#     - Include exact (n, count, rawType, width, pos, size) diagnostics on malformed arrays.
patch_one(
    "cpp/plugins/psbfile/PSBValue.h",
    [
        (
            "Allow empty PSB v4 arrays and add diagnostic details on truncated arrays",
            """            std::uint32_t count{};
            stream->ReadBuffer(&count, n);
            entryLength = stream->ReadI8LE() -
                static_cast<std::uint32_t>(PSBObjType::NumberN8);
            if(entryLength < 1 || entryLength > 4 ||
               stream->GetPosition() > stream->GetSize() ||
               count >
                   (stream->GetSize() - stream->GetPosition()) / entryLength)
                throw std::runtime_error("Invalid or truncated PSB array");""",
            """            std::uint32_t count{};
            stream->ReadBuffer(&count, n);
            const auto rawType = stream->ReadI8LE();
            const int width = static_cast<int>(rawType) -
                static_cast<int>(PSBObjType::NumberN8);
            if(count == 0 && width >= 0 && width <= 4) {
                entryLength = static_cast<std::uint8_t>(width);
                return;
            }
            if(width < 1 || width > 4 ||
               stream->GetPosition() > stream->GetSize() ||
               count > (stream->GetSize() - stream->GetPosition()) /
                       static_cast<std::uint32_t>(width))
                throw std::runtime_error(fmt::format(
                    "Invalid or truncated PSB array (n={}, count={}, rawType=0x{:02x}, width={}, pos={}, size={})",
                    n, count, static_cast<unsigned>(rawType), width,
                    stream->GetPosition(), stream->GetSize()));
            entryLength = static_cast<std::uint8_t>(width);""",
        ),
    ],
)

# 18. D3DAdaptor.cpp:
#     - Zero-clear newly created RGBA render textures immediately so failed motion loads
#       never display uninitialized heap noise / TV static on screen.
patch_one(
    "cpp/plugins/motionplayer/D3DAdaptor.cpp",
    [
        (
            "Clear newly allocated target texture immediately in ensureTargetTexture",
            """        _targetTexture = TVPGetRenderManager()->CreateTexture2D(
            nullptr, 0, static_cast<unsigned int>(_width),
            static_cast<unsigned int>(_height), TVPTextureFormat::RGBA, 0);
        return _targetTexture != nullptr;""",
            """        _targetTexture = TVPGetRenderManager()->CreateTexture2D(
            nullptr, 0, static_cast<unsigned int>(_width),
            static_cast<unsigned int>(_height), TVPTextureFormat::RGBA, 0);
        if(_targetTexture) {
            clearTargetTexture();
        }
        return _targetTexture != nullptr;""",
        ),
    ],
)

# 19. TextStream.cpp:
#     - Fix 5-byte simple-encrypted text header (FE FE <mode> FF FE) from zero-GPL upstream
#       2468785842/krkr2 commit dad1cb1e (previously skipped 4 bytes, shifting UTF-16LE by 1 byte
#       and corrupting encrypted DSP/script files into mojibake).
#     - Also update `size = raw.size()` after stripping BOM to avoid over-reading.
patch_one(
    "cpp/core/base/TextStream.cpp",
    [
        (
            "Include <limits> in TextStream.cpp",
            """#include <cstdint>
#include <uchardet.h>""",
            """#include <cstdint>
#include <limits>
#include <uchardet.h>""",
        ),
        (
            "Read simple-encrypted Kirikiri text from 5-byte header and refresh size after BOM erase",
            """        auto size = static_cast<size_t>(_stream->GetSize() - ofs);
        std::vector<std::uint8_t> raw(size);
        _stream->ReadBuffer(raw.data(), size);

        // ---------- 检查是否加密/压缩 ----------
        if(size >= 3 && raw[0] == 0xFE && raw[1] == 0xFE) {
            std::uint8_t m = raw[2];
            if(m == 0 || m == 1) {
                // 解密 UTF-16 数据
                const auto *src =
                    reinterpret_cast<const char16_t *>(raw.data() + 4);
                size_t len = (size - 4) / 2;
                _buffer.resize(len);
                for(size_t i = 0; i < len; i++) {
                    char16_t ch = src[i];
                    if(m == 0) {
                        if(ch >= 0x20)
                            ch ^= (((ch & 0xfe) << 8) ^ 1);
                    } else if(m == 1) {
                        ch =
                            ((ch & 0xaaaaaaaa) >> 1) | ((ch & 0x55555555) << 1);
                    }
                    _buffer[i] = ch;
                }
                return;
            }""",
            """        const auto fileSize = _stream->GetSize();
        if(ofs > fileSize ||
           fileSize - ofs > std::numeric_limits<size_t>::max())
            TVPThrowExceptionMessage(TVPReadError);
        auto size = static_cast<size_t>(fileSize - ofs);
        if(size == 0)
            return;
        std::vector<std::uint8_t> raw(size);
        _stream->ReadBuffer(raw.data(), size);

        // ---------- 检查是否加密/压缩 ----------
        if(size >= 2 && raw[0] == 0xFE && raw[1] == 0xFE) {
            // Three-byte mode signature + 2-byte UTF-16LE BOM (0xFF 0xFE).
            constexpr size_t headerSize = 5;
            if(size < headerSize || raw[3] != 0xff || raw[4] != 0xfe)
                TVPThrowExceptionMessage(TVPUnsupportedCipherMode, name);
            std::uint8_t m = raw[2];
            if(m == 0 || m == 1) {
                if((size - headerSize) % 2 != 0)
                    TVPThrowExceptionMessage(TVPUnsupportedCipherMode, name);
                const size_t len = (size - headerSize) / 2;
                _buffer.resize(len);
                for(size_t i = 0; i < len; i++) {
                    const size_t offset = headerSize + i * 2;
                    char16_t ch = static_cast<char16_t>(
                        raw[offset] |
                        (static_cast<unsigned int>(raw[offset + 1]) << 8));
                    if(m == 0) {
                        if(ch >= 0x20)
                            ch ^= (((ch & 0xfe) << 8) ^ 1);
                    } else if(m == 1) {
                        ch =
                            ((ch & 0xaaaaaaaa) >> 1) | ((ch & 0x55555555) << 1);
                    }
                    _buffer[i] = ch;
                }
                return;
            }""",
        ),
        (
            "Update size after BOM erase in TextStream.cpp",
            """        std::uint8_t bomSize = 0;
        std::string encoding = checkTextEncoding(raw.data(), size, bomSize);
        raw.erase(raw.begin(), raw.begin() + bomSize);""",
            """        std::uint8_t bomSize = 0;
        std::string encoding = checkTextEncoding(raw.data(), size, bomSize);
        raw.erase(raw.begin(), raw.begin() + bomSize);
        size = raw.size();
        if(size == 0)
            return;""",
        ),
    ],
)

# 20. FreeType.h & FreeType.cpp:
#     - For CJK fonts whose hhea.ascender exceeds units_per_EM (e.g. bundled NotoSansCJK-Regular.ttc
#       with unitsPerEm=1000, hhea.ascender=1160 vs OS/2 sTypoAscender=880), use OS/2 sTypoAscender
#       so the baseline does not push glyphs downward past per-character fade layer bounds.
patch_one(
    "cpp/core/visual/FreeType.h",
    [
        (
            "Route GetAscent and GetUnderline through GetEffectiveAscender",
            """    [[nodiscard]] tjs_int GetAscent() const {
        tjs_int ppem = FTFace->size->metrics.y_ppem;
        tjs_int upe = FTFace->units_per_EM;
        return FTFace->ascender * ppem / upe;
    }
    void GetUnderline(tjs_int &pos, tjs_int &thickness) const {
        tjs_int ppem = FTFace->size->metrics.y_ppem;
        tjs_int upe = FTFace->units_per_EM;
        tjs_int liney = 0; // 下線の位置
        tjs_int height = FT_PosToInt(FTFace->size->metrics.height);
        liney = ((FTFace->ascender - FTFace->underline_position) * ppem) / upe;""",
            """    [[nodiscard]] tjs_int GetEffectiveAscender() const;
    [[nodiscard]] tjs_int GetAscent() const {
        tjs_int ppem = FTFace->size->metrics.y_ppem;
        tjs_int upe = FTFace->units_per_EM;
        return GetEffectiveAscender() * ppem / upe;
    }
    void GetUnderline(tjs_int &pos, tjs_int &thickness) const {
        tjs_int ppem = FTFace->size->metrics.y_ppem;
        tjs_int upe = FTFace->units_per_EM;
        tjs_int liney = 0; // 下線の位置
        tjs_int height = FT_PosToInt(FTFace->size->metrics.height);
        liney = ((GetEffectiveAscender() - FTFace->underline_position) * ppem) / upe;""",
        ),
    ],
)
patch_one(
    "cpp/core/visual/FreeType.cpp",
    [
        (
            "Include FT_TRUETYPE_TABLES_H in FreeType.cpp",
            """#include <ft2build.h>
#include FT_TRUETYPE_UNPATENTED_H""",
            """#include <ft2build.h>
#include FT_TRUETYPE_TABLES_H
#include FT_TRUETYPE_UNPATENTED_H""",
        ),
        (
            "Implement GetEffectiveAscender using OS/2 sTypoAscender when hhea.ascender > units_per_EM",
            """void tFreeTypeFace::SetHeight(int height) {""",
            """tjs_int tFreeTypeFace::GetEffectiveAscender() const {
    tjs_int asc = FTFace->ascender;
    if(asc > FTFace->units_per_EM) {
        if(const auto *os2 = static_cast<const TT_OS2 *>(
               FT_Get_Sfnt_Table(FTFace, FT_SFNT_OS2))) {
            if(os2->sTypoAscender > 0 &&
               os2->sTypoAscender <= FTFace->units_per_EM) {
                asc = os2->sTypoAscender;
            }
        }
    }
    return asc;
}
//---------------------------------------------------------------------------

void tFreeTypeFace::SetHeight(int height) {""",
        ),
        (
            "Use GetAscent() in GetGlyphFromCharcode",
            """        int baseline = (int)(FTFace->ascender) * FTFace->size->metrics.y_ppem /
            FTFace->units_per_EM;""",
            """        int baseline = GetAscent();""",
        ),
        (
            "Use GetAscent() in GetGlyphRectFromCharcode",
            """    int baseline = (int)(FTFace->ascender) * FTFace->size->metrics.y_ppem /
        FTFace->units_per_EM;""",
            """    int baseline = GetAscent();""",
        ),
    ],
)

# 21. StorageIntf.cpp:
#     - Short-circuit empty path in TVPGetLocallyAccessibleName so fstat.dll Storages.deleteFile()
#       on a non-existent backup file (where TVPGetPlacedPath returns "") returns "" instead of
#       throwing `Not supported media type ""` and breaking KAG safeSaveStruct / saveSystemVariables.
patch_one(
    "cpp/core/base/StorageIntf.cpp",
    [
        (
            "Guard empty path in TVPGetLocallyAccessibleName",
            """ttstr TVPGetLocallyAccessibleName(const ttstr &name) {
    if(TJS_strchr(name.c_str(), TVPArchiveDelimiter))
        return TJS_W("");""",
            """ttstr TVPGetLocallyAccessibleName(const ttstr &name) {
    if(name.IsEmpty())
        return TJS_W("");
    if(TJS_strchr(name.c_str(), TVPArchiveDelimiter))
        return TJS_W("");""",
        ),
    ],
)

# 22. motionplayer (PlayerRenderTargets.cpp, PrivateMotionGLL.cpp, PlayerRenderInternal.cpp):
#     - Under software RenderManager (`mgr->IsSoftware()`), `bmAlpha` maps to `AlphaBlend`
#       (`TVPAlphaBlend_HDA`), which holds destination alpha unchanged (0x00 on a freshly cleared
#       D3DAdaptor RGBA texture!). When `captureCanvas` copies that texture to an `ltAlpha` Layer,
#       every pixel has alpha == 0 and the entire motion (e.g. yuzulogo.mtn, title_bg4.mtn) is
#       completely invisible. Switch default software blend to `bmAlphaOnAlpha` (`AlphaBlend_d` /
#       `TVPAlphaBlend_d`), which computes proper Porter-Duff destination alpha.
#     - Also ensure `ensureSharedD3DAdaptor` enables `canvasCaptureEnabled`, allow software
#       `D3DAdaptor` rendering whenever `canvasCaptureEnabled || visible`, and log first 8 draws.
patch_one(
    "cpp/plugins/motionplayer/PlayerRenderTargets.cpp",
    [
        (
            "Include TVPLog.h in PlayerRenderTargets.cpp",
            """#include "RenderManager.h"
#include "SourceCache.h\"""",
            """#include "RenderManager.h"
#include "SourceCache.h"
#include "TVPLog.h\"""",
        ),
        (
            "Use bmAlphaOnAlpha (AlphaBlend_d) for software D3DAdaptor compositing so destination alpha is written",
            """        tTVPBBBltMethod softwareMethodForD3DBlend(int blendLowNibble) {
            switch(blendLowNibble) {
                case 1:
                    return bmPsAdditive;
                case 2:
                case 5:
                    return bmPsSubtractive;
                case 3:
                    return bmPsMultiplicative;
                case 4:
                    return bmPsScreen;
                default:
                    return bmAlpha;
            }
        }""",
            """        tTVPBBBltMethod softwareMethodForD3DBlend(int blendLowNibble) {
            switch(blendLowNibble) {
                case 1:
                    return bmPsAdditive;
                case 2:
                case 5:
                    return bmPsSubtractive;
                case 3:
                    return bmPsMultiplicative;
                case 4:
                    return bmPsScreen;
                default:
                    return bmAlphaOnAlpha;
            }
        }""",
        ),
        (
            "Render software D3DAdaptor target texture when canvasCaptureEnabled or visible is true",
            """        // libkrkr2.so D3DAdaptor_renderFromPlayer @ 0x6ADE24 gates the whole
        // GPU texture pipeline on adaptor+21 canvasCaptureEnabled.
        if(!adaptor->getCanvasCaptureEnabled()) {
            return true;
        }""",
            """        // On embedded software hosts without a native D3D child overlay window,
        // populate the offscreen target texture whenever capture or visible is enabled.
        if(!adaptor->getCanvasCaptureEnabled() && !adaptor->getVisible()) {
            return true;
        }""",
        ),
        (
            "Log first 8 D3DAdaptor software/GPU render passes with alpha coverage telemetry",
            """        for(auto &item : _runtime->preparedRenderItems) {
            if(shouldSkipD3DRenderItemLike_0x6ADFBC(item, _preview)) {
                continue;
            }""",
            """        int drawnItems = 0;
        for(auto &item : _runtime->preparedRenderItems) {
            if(shouldSkipD3DRenderItemLike_0x6ADFBC(item, _preview)) {
                continue;
            }""",
        ),
        (
            "Count drawn items and log alpha coverage on first 8 D3DAdaptor renders",
            """            if(item.meshType == 0) {
                operateD3DAffine(method, targetTexture, targetRect, item,
                                 sourceTexture);
            } else if(item.meshType == 1) {
                const auto meshPoints = tessellateBezierPatch(
                    item.meshPoints, item.meshDivX, item.meshDivY, 0.5, 0.5);
                operateD3DMesh(method, targetTexture, targetRect, item,
                               sourceTexture, meshPoints);
            } else if(item.meshType == 2) {
                const auto meshPoints =
                    buildOffsetMeshPoints(item.meshPoints, 0.5, 0.5);
                operateD3DMesh(method, targetTexture, targetRect, item,
                               sourceTexture, meshPoints);
            }
        }

        return true;""",
            """            if(item.meshType == 0) {
                operateD3DAffine(method, targetTexture, targetRect, item,
                                 sourceTexture);
                ++drawnItems;
            } else if(item.meshType == 1) {
                const auto meshPoints = tessellateBezierPatch(
                    item.meshPoints, item.meshDivX, item.meshDivY, 0.5, 0.5);
                operateD3DMesh(method, targetTexture, targetRect, item,
                               sourceTexture, meshPoints);
                ++drawnItems;
            } else if(item.meshType == 2) {
                const auto meshPoints =
                    buildOffsetMeshPoints(item.meshPoints, 0.5, 0.5);
                operateD3DMesh(method, targetTexture, targetRect, item,
                               sourceTexture, meshPoints);
                ++drawnItems;
            }
        }

        static int s_d3dDrawLogCount = 0;
        if(s_d3dDrawLogCount < 8) {
            ++s_d3dDrawLogCount;
            int alphaNZ = 0;
            int rgbNZ = 0;
            int samples = 0;
            if(const auto *base = static_cast<const std::uint8_t *>(
                   targetTexture->GetScanLineForRead(0))) {
                const int pitch = targetTexture->GetPitch();
                const int tw = static_cast<int>(targetTexture->GetWidth());
                const int th = static_cast<int>(targetTexture->GetHeight());
                if(pitch > 0 && tw > 0 && th > 0) {
                    for(int r = 0; r < 16; ++r) {
                        const int y = (r * th) / 16;
                        const auto *row = base + static_cast<size_t>(y) * pitch;
                        for(int c = 0; c < 16; ++c) {
                            const int x = (c * tw) / 16;
                            const int off = x * 4;
                            ++samples;
                            if(row[off + 3] != 0)
                                ++alphaNZ;
                            if(row[off] != 0 || row[off + 1] != 0 ||
                               row[off + 2] != 0)
                                ++rgbNZ;
                        }
                    }
                }
            }
            G_PluginLog.info(
                "SHINKI_EMU_KRKR_DBG D3DAdaptor::render #{} path={} cap={} vis={} items={} drawn={} alphaNZ={}/{} rgbNZ={}/{}",
                s_d3dDrawLogCount, motionPath,
                adaptor->getCanvasCaptureEnabled() ? 1 : 0,
                adaptor->getVisible() ? 1 : 0,
                _runtime->preparedRenderItems.size(), drawnItems,
                alphaNZ, samples, rgbNZ, samples);
        }

        return true;""",
        ),
    ],
)
patch_one(
    "cpp/plugins/motionplayer/PrivateMotionGLL.cpp",
    [
        (
            "Use bmAlphaOnAlpha (AlphaBlend_d) for software PrivateMotionGLL compositing",
            """            case 4:
                return bmPsScreen;
            default:
                return bmAlpha;
        }
    }

    const char *
    gpuMethodNameForPrivateMotionGLLLike_0x6DD56C(int blendLowNibble,""",
            """            case 4:
                return bmPsScreen;
            default:
                return bmAlphaOnAlpha;
        }
    }

    const char *
    gpuMethodNameForPrivateMotionGLLLike_0x6DD56C(int blendLowNibble,""",
        ),
    ],
)
patch_one(
    "cpp/plugins/motionplayer/PlayerRenderInternal.cpp",
    [
        (
            "Enable canvasCaptureEnabled on shared D3DAdaptor",
            """        s_sharedAdaptor->setVisible(true);
        return s_sharedAdaptor.get();""",
            """        s_sharedAdaptor->setVisible(true);
        s_sharedAdaptor->setCanvasCaptureEnabled(true);
        return s_sharedAdaptor.get();""",
        ),
    ],
)

# 23. MobileFileBackend.cpp:
#     CRITICAL iOS OOM & startup-latency fix!
#     Upstream MobileFileBackend::Open() tried CocosFileBackend::Open() BEFORE LocalFileBackend::Open().
#     Because CocosFileBackend::OpenRead() calls FileUtils::getDataFromFile() and copies the entire file
#     into a tTVPMemoryStream, EVERY read open of a real local .xp3 archive (including 2.6 GB data.xp3
#     and multi-hundred-MB voice.xp3/bgimage.xp3 across up to 8 cached archive handles) allocated 2x the
#     entire archive in RAM and read gigabytes sequentially — causing multi-minute boot times and
#     deterministic iOS Jetsam SIGKILL crashes mid-story during fast-forward.
#     Prefer streaming LocalFileBackend whenever the file exists on the local filesystem, keeping
#     CocosFileBackend strictly as fallback for bundled virtual assets.
patch_one(
    "cpp/core/environ/MobileFileBackend.cpp",
    [
        (
            "Prefer streaming LocalFileBackend over whole-file CocosFileBackend for real local files",
            """std::unique_ptr<tTJSBinaryStream>
MobileFileBackend::Open(const ttstr &storageName, const ttstr &localName,
                        tjs_uint32 flags) {
    if((flags & TJS_BS_ACCESS_MASK) == TJS_BS_READ) {
        if(auto stream = Cocos.Open(storageName, localName, flags))
            return stream;
    }
    return Local.Open(storageName, localName, flags);
}

//---------------------------------------------------------------------------
std::unique_ptr<tTJSBinaryStream>
MobileFileBackend::OpenRead(const ttstr &path) {
    if(auto stream = Cocos.OpenRead(path))
        return stream;
    return Local.OpenRead(path);
}

//---------------------------------------------------------------------------
bool MobileFileBackend::Exists(const ttstr &path) {
    return Cocos.Exists(path) || Local.Exists(path);
}""",
            """std::unique_ptr<tTJSBinaryStream>
MobileFileBackend::Open(const ttstr &storageName, const ttstr &localName,
                        tjs_uint32 flags) {
    if((flags & TJS_BS_ACCESS_MASK) == TJS_BS_READ) {
        if(!localName.IsEmpty() && Local.Exists(localName))
            return Local.Open(storageName, localName, flags);
        if(auto stream = Cocos.Open(storageName, localName, flags))
            return stream;
    }
    return Local.Open(storageName, localName, flags);
}

//---------------------------------------------------------------------------
std::unique_ptr<tTJSBinaryStream>
MobileFileBackend::OpenRead(const ttstr &path) {
    if(!path.IsEmpty() && Local.Exists(path))
        return Local.OpenRead(path);
    if(auto stream = Cocos.OpenRead(path))
        return stream;
    return Local.OpenRead(path);
}

//---------------------------------------------------------------------------
bool MobileFileBackend::Exists(const ttstr &path) {
    return (!path.IsEmpty() && Local.Exists(path)) || Cocos.Exists(path);
}""",
        ),
    ],
)

# 24. [DSH-PATCH-24 20261208 · DSH/苏苏] GraphicsLoaderIntf.cpp: iOS 图形缓存上限 512MB → 192MB
#     桌面默认 512MB 的 TVPGraphicCacheLimit 在 iPhone/LiveContainer 上会把切景峰值推到 ~1.0GB
#     （Neon 模拟器实测 physFootprint 1001.9MB），长局/快进易被 Jetsam 静默杀。
#     192MB 约合 24 张 1080p 原图，可把峰值压到 ~600MB 以内；非 iOS 平台行为保持不变。
#     回滚：删除本段（第 24 段）后重新构建 krkr2 即可恢复 512MB。
patch_one(
    "cpp/core/visual/GraphicsLoaderIntf.cpp",
    [
        (
            "iOS: cap TVPGraphicCacheLimit at 192MB",
            """    if(TVPGraphicCacheLimit > 512 * 1024 * 1024) // max for 512M
        TVPGraphicCacheLimit = 512 * 1024 * 1024;""",
            """#ifdef TVP_PLATFORM_IOS
    // [DSH-PATCH-24] iPhone / LiveContainer: 桌面 512MB 缓存在 iOS 上峰值过高，收紧到 192MB。
    // 192MB ≈ 24 张 1080p 原图，切景峰值压到 ~600MB 以内；非 iOS 分支保持原行为。
    if(TVPGraphicCacheLimit > 192 * 1024 * 1024)
        TVPGraphicCacheLimit = 192 * 1024 * 1024;
#else
    if(TVPGraphicCacheLimit > 512 * 1024 * 1024) // max for 512M
        TVPGraphicCacheLimit = 512 * 1024 * 1024;
#endif""",
        ),
    ],
)

# 24b. [AGT-Neon 20261214] TextRender.cpp:
#      Implement real align/valign/defaultAlign/defaultValign, true rendered text bounding box
#      (renderLeft/renderTop/renderRight/renderBottom/renderLines), setFont/setStyle/edgeColor,
#      and font-size synchronization in updateFont(). Fixes Yuzusoft choice button text
#      (SelectLayer.tjs -> TextRender.tjs) pinning to the top-left border of choice bars.
patch_one(
    "cpp/plugins/TextRender.cpp",
    [
        (
            "Add <algorithm> and <cmath> to TextRender.cpp",
            """#include <spdlog/spdlog.h>""",
            """#include <algorithm>
#include <cmath>
#include <limits>
#include <spdlog/spdlog.h>""",
        ),
        (
            "Add align/valign/shadowDiff to TextRenderState and serialize/deserialize",
            """    int lineSpacing = 6;
    int pitch = 0;
    int lineSize = 0;

    bool renderOver = false;""",
            """    int lineSpacing = 6;
    int pitch = 0;
    int lineSize = 0;
    int align = -1;
    int valign = -1;
    int shadowDiff = 0;

    bool renderOver = false;""",
        ),
        (
            "Serialize align/valign/shadowDiff in TextRenderState",
            """        setprop(dict, lineSpacing);
        setprop(dict, pitch);
        setprop(dict, lineSize);

        auto res = tTJSVariant(dict, dict);""",
            """        setprop(dict, lineSpacing);
        setprop(dict, pitch);
        setprop(dict, lineSize);
        setprop(dict, align);
        setprop(dict, valign);
        setprop(dict, shadowDiff);

        auto res = tTJSVariant(dict, dict);""",
        ),
        (
            "Deserialize align/valign/shadowDiff in TextRenderState",
            """        getprop(dict, lineSpacing);
        getprop(dict, pitch);
        getprop(dict, lineSize);
    }""",
            """        getprop(dict, lineSpacing);
        getprop(dict, pitch);
        getprop(dict, lineSize);
        getprop(dict, align);
        getprop(dict, valign);
        getprop(dict, shadowDiff);
    }""",
        ),
        (
            "Add internal line metadata to CharacterInfo",
            """    int x = 0;
    int y = 0;
    int cw = 0;
    int size = 0;""",
            """    int x = 0;
    int y = 0;
    int cw = 0;
    int size = 0;
    int lineIndex = 0;
    int lineAlign = -1;""",
        ),
        (
            "Add setFont/setStyle/align/valign/edgeColor/renderBounds to TextRenderBase",
            """    void setDefault(tTJSVariant defaultSettings);
    void setOption(tTJSVariant options);
    tTJSVariant getCharacters(int start, int end);
    void clear();
    void done();""",
            """    void setDefault(tTJSVariant defaultSettings);
    void setFont(tTJSVariant fontSettings);
    void setStyle(tTJSVariant styleSettings);
    void setOption(tTJSVariant options);
    tTJSVariant getCharacters(int start, int end);
    void clear();
    void done();""",
        ),
        (
            "Expose align/valign/edgeColor and true bounding-box getters on TextRenderBase",
            """    property_accessor_cast(shadowColor, RgbColor, tjs_int, m_state.shadowColor);
    property_accessor(edge, bool, m_state.edge);
    property_accessor(lineSpacing, int, m_state.lineSpacing);
    property_accessor(pitch, int, m_state.pitch);
    property_accessor(lineSize, int, m_state.lineSize);

    property_accessor(renderOver, bool, m_state.renderOver);
    property_accessor(renderDelay, int, m_state.renderDelay);
    property_accessor(renderLeft, int, m_x);
    int get_renderRight() const { return m_x + m_boxWidth; }
    void set_renderRight(int v) { m_boxWidth = v - m_x; };
    property_accessor(renderTop, int, m_y);
    int get_renderBottom() const { return m_y + m_boxHeight; }
    void set_renderBottom(int v) { m_boxHeight = v - m_y; };
    property_accessor(renderText, ttstr, m_state.renderText);
    int get_renderCount() const { return m_state.renderText.length(); }
    void set_renderCount(int v) { throw "avoid to set renderCount"; };

    property_accessor(defaultBold, bool, m_default.bold);
    property_accessor(defaultItalic, bool, m_default.italic);
    property_accessor_string(defaultFace, m_default.face);
    property_accessor(defaultFontSize, int, m_default.fontSize);
    property_accessor(defaultFontScale, float, m_default.fontScale);
    property_accessor_cast(defaultChColor, RgbColor, tjs_int,
                           m_default.chColor);
    property_accessor(defaultRubySize, int, m_default.rubySize);
    property_accessor(defaultRubyOffset, int, m_default.rubyOffset);
    property_accessor(defaultShadow, bool, m_default.shadow);
    property_accessor_cast(defaultShadowColor, RgbColor, tjs_int,
                           m_default.shadowColor);
    property_accessor(defaultEdge, bool, m_default.edge);
    property_accessor(defaultLineSpacing, int, m_default.lineSpacing);
    property_accessor(defaultPitch, int, m_default.pitch);
    property_accessor(defaultLineSize, int, m_default.lineSize);

private:
    int m_boxWidth = 0;
    int m_boxHeight = 0;

    int m_x = 0;
    int m_y = 0;""",
            """    property_accessor_cast(shadowColor, RgbColor, tjs_int, m_state.shadowColor);
    property_accessor(shadowDiff, int, m_state.shadowDiff);
    property_accessor(edge, bool, m_state.edge);
    property_accessor_cast(edgeColor, RgbColor, tjs_int, m_state.edgeColor);
    property_accessor(lineSpacing, int, m_state.lineSpacing);
    property_accessor(pitch, int, m_state.pitch);
    property_accessor(lineSize, int, m_state.lineSize);
    property_accessor(align, int, m_state.align);
    property_accessor(valign, int, m_state.valign);

    property_accessor(renderOver, bool, m_state.renderOver);
    property_accessor(renderDelay, int, m_state.renderDelay);
    int get_renderLeft();
    void set_renderLeft(int v) { m_renderLeft = v; }
    int get_renderRight();
    void set_renderRight(int v) { m_renderRight = v; }
    int get_renderTop();
    void set_renderTop(int v) { m_renderTop = v; }
    int get_renderBottom();
    void set_renderBottom(int v) { m_renderBottom = v; }
    int get_renderLines() const { return m_characters.empty() ? 0 : (m_lineIndex + 1); }
    void set_renderLines(int) {}
    property_accessor(renderText, ttstr, m_state.renderText);
    int get_renderCount() const { return m_state.renderText.length(); }
    void set_renderCount(int v) { throw "avoid to set renderCount"; };

    property_accessor(defaultBold, bool, m_default.bold);
    property_accessor(defaultItalic, bool, m_default.italic);
    property_accessor_string(defaultFace, m_default.face);
    property_accessor(defaultFontSize, int, m_default.fontSize);
    property_accessor(defaultFontScale, float, m_default.fontScale);
    property_accessor_cast(defaultChColor, RgbColor, tjs_int,
                           m_default.chColor);
    property_accessor(defaultRubySize, int, m_default.rubySize);
    property_accessor(defaultRubyOffset, int, m_default.rubyOffset);
    property_accessor(defaultShadow, bool, m_default.shadow);
    property_accessor_cast(defaultShadowColor, RgbColor, tjs_int,
                           m_default.shadowColor);
    property_accessor(defaultShadowDiff, int, m_default.shadowDiff);
    property_accessor(defaultEdge, bool, m_default.edge);
    property_accessor_cast(defaultEdgeColor, RgbColor, tjs_int,
                           m_default.edgeColor);
    property_accessor(defaultLineSpacing, int, m_default.lineSpacing);
    property_accessor(defaultPitch, int, m_default.pitch);
    property_accessor(defaultLineSize, int, m_default.lineSize);
    property_accessor(defaultAlign, int, m_default.align);
    property_accessor(defaultValign, int, m_default.valign);

private:
    int m_boxWidth = 0;
    int m_boxHeight = 0;

    int m_x = 0;
    int m_y = 0;
    int m_lineIndex = 0;
    int m_lineMaxSize = 0;
    int m_renderLeft = 0;
    int m_renderTop = 0;
    int m_renderRight = 0;
    int m_renderBottom = 0;
    bool m_aligned = false;
    void applyAlignment();""",
        ),
        (
            "Handle %C / %R / %L inline alignment tags in render()",
            """                    case 'C': // TODO: Centre
                        dbg_print(TJS_W("centre"));
                        break;
                    case 'R': // TODO: Right
                        dbg_print(TJS_W("right"));
                        break;
                    case 'L': // TODO: Left
                        dbg_print(TJS_W("left"));
                        break;""",
            """                    case 'C':
                        m_state.align = 0;
                        break;
                    case 'R':
                        m_state.align = 1;
                        break;
                    case 'L':
                        m_state.align = -1;
                        break;""",
        ),
        (
            "Implement line tracking, effective font size, and alignment in TextRenderBase",
            """void TextRenderBase::performLinebreak() {
    auto rasterizer = GetCurrentRasterizer();
    m_x = m_indent;
    m_isBeginningOfLine = true;
    m_y += rasterizer->GetAscentHeight() + m_state.lineSpacing;
}""",
            """void TextRenderBase::performLinebreak() {
    updateFont();
    int effectiveSize = std::max(1, static_cast<int>(std::lround(m_state.fontSize * m_state.fontScale)));
    int lineAdvance = std::max(m_state.lineSize, std::max(m_lineMaxSize, effectiveSize));
    m_x = m_indent;
    m_isBeginningOfLine = true;
    m_y += lineAdvance + m_state.lineSpacing;
    m_lineIndex++;
    m_lineMaxSize = 0;
}""",
        ),
        (
            "Sync rasterizer font before measuring each character and record line metadata",
            """    auto rasterizer = GetCurrentRasterizer();
    auto text_height = rasterizer->GetAscentHeight();

    int advance_width = 0, advance_height = 0;

    rasterizer->GetTextExtent(ch, advance_width, advance_height);

    CharacterInfo info{
        m_state.bold,
        m_state.italic,
        false,
        false,
        m_state.face,
        0,
        0,
        advance_width,
        text_height,
        m_state.chColor,
        (m_state.edge ? m_state.edgeColor : 0),
        (m_state.shadow ? m_state.shadowColor : 0),
        (ttstr() + ch),
    };""",
            """    updateFont();
    auto rasterizer = GetCurrentRasterizer();
    int effectiveSize = std::max(1, static_cast<int>(std::lround(m_state.fontSize * m_state.fontScale)));

    int advance_width = 0, advance_height = 0;

    rasterizer->GetTextExtent(ch, advance_width, advance_height);
    if(advance_width <= 0)
        advance_width = effectiveSize;

    CharacterInfo info{
        m_state.bold,
        m_state.italic,
        false,
        false,
        m_state.face,
        0,
        0,
        advance_width,
        effectiveSize,
        m_lineIndex,
        m_state.align,
        m_state.chColor,
        (m_state.edge ? m_state.edgeColor : 0),
        (m_state.shadow ? m_state.shadowColor : 0),
        (ttstr() + ch),
    };""",
        ),
        (
            "Track lineMaxSize and box-width wrapping safely in flush()",
            """        if(m_boxWidth < new_x) {
            if(force) {
                performLinebreak();
                x = m_x;
                new_x = advance_width + x + m_state.pitch;
            } else {
                performLinebreak();
                flush(true);
                return;
            }
        }

        ch.x = x;
        ch.y = m_y;

        x = new_x;
    }

    m_x = x;
    m_characters.insert(m_characters.end(), m_buffer.begin(), m_buffer.end());""",
            """        if(m_boxWidth > 0 && x > m_indent && m_boxWidth < x + advance_width) {
            if(force) {
                performLinebreak();
                x = m_x;
                new_x = advance_width + x + m_state.pitch;
            } else {
                performLinebreak();
                flush(true);
                return;
            }
        }

        ch.x = x;
        ch.y = m_y;
        ch.lineIndex = m_lineIndex;
        ch.lineAlign = m_state.align;
        if(ch.size > m_lineMaxSize)
            m_lineMaxSize = ch.size;

        x = new_x;
    }

    m_x = x;
    m_aligned = false;
    m_characters.insert(m_characters.end(), m_buffer.begin(), m_buffer.end());""",
        ),
        (
            "Implement setFont, setStyle, applyAlignment, true render bounds, and updated clear/done/updateFont",
            """void TextRenderBase::setDefault(tTJSVariant defaultSettings) {
    dbg_print(TJS_W("set default format"));
    m_default.deserialize(defaultSettings);
}

void TextRenderBase::setOption(tTJSVariant options) {
    dbg_print(TJS_W("set option"));
    m_options.deserialize(options);
}

tTJSVariant TextRenderBase::getCharacters(int start, int end) {
    // TODO: only (0, 0) is observed
    auto array = TJSCreateArrayObject();
    dbg_print(TVPFormatMessage(TJS_W("get characters: [%1, %2]"), start, end));

    if((end < start) || (start == 0 && end == 0)) {
        for(size_t i = 0, cnt = m_characters.size(); i < cnt; ++i) {
            auto ch = m_characters[i].serialize();
            array->PropSetByNum(TJS_MEMBERENSURE, i, &ch, array);
        }
    } else {
        // TODO: unknown behaviour
    }

    return tTJSVariant(array, array);
}

void TextRenderBase::clear() {
    dbg_print(TJS_W("clear character buffer and format"));

    m_characters.clear();

    m_state = m_default;
    m_overflow = false;

    m_x = 0;
    m_y = 0;
    m_indent = 0;

    m_isBeginningOfLine = true;

    updateFont();
}

void TextRenderBase::updateFont() {
    auto rasterizer = GetCurrentRasterizer();
    auto font = tTVPFont{
        m_state.fontSize, // height of text
        static_cast<tjs_uint32>((m_state.bold ? TVP_TF_BOLD : 0) |
                                (m_state.italic ? TVP_TF_ITALIC : 0)),
        0,
        m_state.face, // TODO: this may fuck up the font settings by
                      // forcing the fallback font (in most cases)
    };

    rasterizer->ApplyFont(font);
}

void TextRenderBase::done() {
    dbg_print(TJS_W("flush character buffer"));
    flush();
}""",
            """void TextRenderBase::setDefault(tTJSVariant defaultSettings) {
    dbg_print(TJS_W("set default format"));
    m_default.deserialize(defaultSettings);
    if(m_characters.empty() && m_buffer.empty()) {
        m_state = m_default;
        updateFont();
    }
}

void TextRenderBase::setFont(tTJSVariant fontSettings) {
    m_state.deserialize(fontSettings);
    updateFont();
}

void TextRenderBase::setStyle(tTJSVariant styleSettings) {
    m_state.deserialize(styleSettings);
}

void TextRenderBase::setOption(tTJSVariant options) {
    dbg_print(TJS_W("set option"));
    m_options.deserialize(options);
}

void TextRenderBase::applyAlignment() {
    if(!m_buffer.empty())
        flush();
    if(m_aligned)
        return;
    m_aligned = true;

    if(m_characters.empty()) {
        m_renderLeft = m_renderTop = m_renderRight = m_renderBottom = 0;
        return;
    }

    // 1. Horizontal alignment per line (-1: left, 0: center, 1: right)
    if(m_boxWidth > 0) {
        size_t i = 0;
        while(i < m_characters.size()) {
            const int line = m_characters[i].lineIndex;
            size_t j = i;
            int minX = std::numeric_limits<int>::max();
            int maxX = std::numeric_limits<int>::min();
            int lineAlign = m_characters[i].lineAlign;
            while(j < m_characters.size() && m_characters[j].lineIndex == line) {
                minX = std::min(minX, m_characters[j].x);
                maxX = std::max(maxX, m_characters[j].x + m_characters[j].cw);
                ++j;
            }
            const int lineW = std::max(0, maxX - minX);
            int dx = 0;
            if(lineAlign == 0) {
                dx = (m_boxWidth - lineW) / 2 - minX;
            } else if(lineAlign > 0) {
                dx = (m_boxWidth - lineW) - minX;
            }
            if(dx != 0) {
                for(size_t k = i; k < j; ++k)
                    m_characters[k].x += dx;
            }
            i = j;
        }
    }

    // 2. Vertical alignment across the entire rendered block (-1: top, 0: middle, 1: bottom)
    int minY = std::numeric_limits<int>::max();
    int maxY = std::numeric_limits<int>::min();
    for(const auto &ch : m_characters) {
        minY = std::min(minY, ch.y);
        maxY = std::max(maxY, ch.y + std::max(ch.size, m_state.lineSize));
    }
    const int totalH = std::max(0, maxY - minY);
    if(m_boxHeight > 0) {
        int dy = 0;
        if(m_state.valign == 0) {
            dy = (m_boxHeight - totalH) / 2 - minY;
        } else if(m_state.valign > 0) {
            dy = (m_boxHeight - totalH) - minY;
        }
        if(dy != 0) {
            for(auto &ch : m_characters)
                ch.y += dy;
        }
    }

    // 3. Record true rendered bounding box for getRect() / renderLeft..Bottom
    int rL = std::numeric_limits<int>::max();
    int rT = std::numeric_limits<int>::max();
    int rR = std::numeric_limits<int>::min();
    int rB = std::numeric_limits<int>::min();
    for(const auto &ch : m_characters) {
        rL = std::min(rL, ch.x);
        rT = std::min(rT, ch.y);
        rR = std::max(rR, ch.x + ch.cw);
        rB = std::max(rB, ch.y + std::max(ch.size, m_state.lineSize));
    }
    m_renderLeft = rL;
    m_renderTop = rT;
    m_renderRight = rR;
    m_renderBottom = rB;
}

int TextRenderBase::get_renderLeft() { applyAlignment(); return m_renderLeft; }
int TextRenderBase::get_renderRight() { applyAlignment(); return m_renderRight; }
int TextRenderBase::get_renderTop() { applyAlignment(); return m_renderTop; }
int TextRenderBase::get_renderBottom() { applyAlignment(); return m_renderBottom; }

tTJSVariant TextRenderBase::getCharacters(int start, int end) {
    applyAlignment();
    auto array = TJSCreateArrayObject();
    dbg_print(TVPFormatMessage(TJS_W("get characters: [%1, %2]"), start, end));

    if((end < start) || (start == 0 && end == 0)) {
        for(size_t i = 0, cnt = m_characters.size(); i < cnt; ++i) {
            auto ch = m_characters[i].serialize();
            array->PropSetByNum(TJS_MEMBERENSURE, i, &ch, array);
        }
    } else {
        size_t s = static_cast<size_t>(std::max(0, start));
        size_t e = std::min(m_characters.size(), static_cast<size_t>(std::max(0, end)));
        for(size_t i = s; i < e; ++i) {
            auto ch = m_characters[i].serialize();
            array->PropSetByNum(TJS_MEMBERENSURE, static_cast<tjs_int>(i - s), &ch, array);
        }
    }

    return tTJSVariant(array, array);
}

void TextRenderBase::clear() {
    dbg_print(TJS_W("clear character buffer and format"));

    m_characters.clear();
    m_buffer.clear();

    m_state = m_default;
    m_overflow = false;

    m_x = 0;
    m_y = 0;
    m_lineIndex = 0;
    m_lineMaxSize = 0;
    m_renderLeft = 0;
    m_renderTop = 0;
    m_renderRight = 0;
    m_renderBottom = 0;
    m_aligned = false;
    m_indent = 0;

    m_isBeginningOfLine = true;

    updateFont();
}

void TextRenderBase::updateFont() {
    auto rasterizer = GetCurrentRasterizer();
    int effectiveSize = std::max(1, static_cast<int>(std::lround(m_state.fontSize * m_state.fontScale)));
    auto font = tTVPFont{
        effectiveSize, // height of text
        static_cast<tjs_uint32>((m_state.bold ? TVP_TF_BOLD : 0) |
                                (m_state.italic ? TVP_TF_ITALIC : 0)),
        0,
        m_state.face,
    };

    rasterizer->ApplyFont(font);
}

void TextRenderBase::done() {
    dbg_print(TJS_W("flush character buffer"));
    flush();
    applyAlignment();
}""",
        ),
        (
            "Register setFont, setStyle, align, valign, edgeColor, shadowDiff, renderLines on TextRenderBase",
            """    NCB_METHOD(setDefault);
    NCB_METHOD(setOption);""",
            """    NCB_METHOD(setDefault);
    NCB_METHOD(setFont);
    NCB_METHOD(setStyle);
    NCB_METHOD(setOption);""",
        ),
        (
            "Register alignment, edgeColor, shadowDiff, and renderLines properties in NCB_REGISTER_CLASS",
            """    property_delegate(renderBottom);

    property_delegate(vertical);""",
            """    property_delegate(renderBottom);
    property_delegate(renderLines);

    property_delegate(vertical);""",
        ),
        (
            "Register align/valign/edgeColor/shadowDiff delegates in NCB_REGISTER_CLASS",
            """    property_delegate(shadow);
    property_delegate(edge);
    property_delegate(lineSpacing);
    property_delegate(pitch);
    property_delegate(lineSize);

    property_delegate(defaultBold);""",
            """    property_delegate(shadow);
    property_delegate(shadowColor);
    property_delegate(shadowDiff);
    property_delegate(edge);
    property_delegate(edgeColor);
    property_delegate(lineSpacing);
    property_delegate(pitch);
    property_delegate(lineSize);
    property_delegate(align);
    property_delegate(valign);

    property_delegate(defaultBold);""",
        ),
        (
            "Register defaultAlign/defaultValign/defaultEdgeColor/defaultShadowDiff in NCB_REGISTER_CLASS",
            """    property_delegate(defaultShadow);
    property_delegate(defaultEdge);
    property_delegate(defaultLineSpacing);
    property_delegate(defaultPitch);
    property_delegate(defaultLineSize);
};""",
            """    property_delegate(defaultShadow);
    property_delegate(defaultShadowColor);
    property_delegate(defaultShadowDiff);
    property_delegate(defaultEdge);
    property_delegate(defaultEdgeColor);
    property_delegate(defaultLineSpacing);
    property_delegate(defaultPitch);
    property_delegate(defaultLineSize);
    property_delegate(defaultAlign);
    property_delegate(defaultValign);
};""",
        ),
    ],
)
PY

# [DSH-PATCH-24 20261208] TVPAddLog 在 iOS 嵌入式构建里是空宏（字符串不会进二进制），
# 因此门禁改为「源码级断言」：patch 后必须能在源文件里看到 192MB 常量。
if ! grep -q "192 \* 1024 \* 1024" "${SRC_DIR}/cpp/core/visual/GraphicsLoaderIntf.cpp"; then
  echo "::error::[DSH-PATCH-24] GraphicsLoaderIntf.cpp does not contain the 192MB cap" >&2
  exit 1
fi
# [DSH-PATCH-26 20261208 · DSH/苏苏] NativeSession::shutdown(): 销毁 VM 前强制两轮 GC
#   根因：第二次 open() 时，上一局残留的脚本对象（menus.tjs / mainwindow.tjs 的 finalize）会在
#   已释放的全局上取属性 → "Accessing to nullptr object" → startup.tjs 抛错 → open() 返回 7；
#   随后 system_uninit 再抛 "Cannot convert (() to Object)"，runtime_poisoned 被置位 → 再开 status=3。
#   修法：在 TVPUninitScriptEngine() 之前先 GC，让这些对象在全局仍有效时完成析构。
python3 - "${SRC_DIR}/shinki/native/NativeSession.cpp" << 'PY_DSH26'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
inc = '#include "base/SysInitIntf.h"'
blk = ("    TJS::TJSExecutionCancelled = nullptr;\n"
       "    TJS::TJSExecutionCancellationContext = nullptr;\n"
       "    std::exception_ptr failure;")
gc = ("    // [DSH-PATCH-26 20261208] destroy-VM 前先跑两轮 GC：让上一局残留的脚本对象\n"
      "    // （menus.tjs / mainwindow.tjs 的 finalize）在全局仍有效时完成析构，\n"
      "    // 避免第二次 open() 时访问已释放对象，进而把 runtime_poisoned 置位。\n"
      "    if(auto *vm = TVPGetScriptEngine()) {\n"
      "        vm->DoGarbageCollection();\n"
      "        vm->DoGarbageCollection();\n"
      "    }\n")
assert t.count(inc) == 1, ("include", t.count(inc))
assert t.count(blk) == 1, ("block", t.count(blk))
t = t.replace(inc, inc + '\n#include "base/ScriptMgnIntf.h" // [DSH-PATCH-26] TVPGetScriptEngine()', 1)
t = t.replace(blk, gc + blk, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched shutdown GC: DSH-PATCH-26")
PY_DSH26
grep -q 'DSH-PATCH-26' "${SRC_DIR}/shinki/native/NativeSession.cpp" || { echo "::error::[DSH-PATCH-26] not applied" >&2; exit 1; }
# [DSH-PATCH-27 20261208 · DSH/苏苏] shutdown 失败时打印 eTJS 脚本栈，定位 "Cannot convert (() to Object)" 来源
python3 - "${SRC_DIR}/shinki/native/NativeSession.cpp" << 'PY_DSH27'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
old = '            spdlog::error("SHINKI_EMU_KRKR_NATIVE_SHUTDOWN_FAILED step={} tjs={}", step, ex.getMessage().AsStdString());'
new = ('            // [DSH-PATCH-27] log TJS trace on shutdown failure\n'
       '            std::string trace;\n'
       '            if(auto *se = dynamic_cast<const TJS::eTJSScriptError *>(&ex)) { trace = se->GetTrace().AsStdString(); }\n'
       '            spdlog::error("SHINKI_EMU_KRKR_NATIVE_SHUTDOWN_FAILED step={} tjs={} trace={}",\n'
       '                step, ex.getMessage().AsStdString(), trace);')
assert t.count(old) == 1, ("anchor", t.count(old))
t = t.replace(old, new, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched shutdown trace: DSH-PATCH-27")
PY_DSH27
grep -q 'DSH-PATCH-27' "${SRC_DIR}/shinki/native/NativeSession.cpp" || { echo "::error::[DSH-PATCH-27] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-27 (TJS trace on shutdown failure)"

# [DSH-PATCH-28 20261208] log member name on TJS_E_ACCESSDENYED (read-only property write)
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsError.cpp" << 'PY_DSH28'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
old = ("            case TJS_E_ACCESSDENYED:\n"
       "                TJS_eTJSError(TJSAccessDenyed);\n")
new = ("            case TJS_E_ACCESSDENYED:\n"
       "                // [DSH-PATCH-28] include the member name so the caller can see\n"
       "                // which property rejected the write (diagnostics only).\n"
       "                if(name) {\n"
       "                    ttstr _dshMsg(TJSAccessDenyed);\n"
       "                    _dshMsg += TJS_W(\" [member=\");\n"
       "                    _dshMsg += name;\n"
       "                    _dshMsg += TJS_W(\"]\");\n"
       "                    TJS_eTJSError(_dshMsg);\n"
       "                } else {\n"
       "                    TJS_eTJSError(TJSAccessDenyed);\n"
       "                }\n")
assert t.count(old) == 1, ("anchor", t.count(old))
t = t.replace(old, new, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched access-denied member logging: DSH-PATCH-28")
PY_DSH28
grep -q 'DSH-PATCH-28' "${SRC_DIR}/cpp/core/tjs2/tjsError.cpp" || { echo "::error::[DSH-PATCH-28] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-28 (access-denied member logging)"

# [DSH-PATCH-29 20261209] diagnostic: allow skipping TVPSystemUninit between sessions
python3 - "${SRC_DIR}/shinki/native/NativeSession.cpp" << 'PY_DSH29'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
inc = '#include "base/ScriptMgnIntf.h" // [DSH-PATCH-26] TVPGetScriptEngine()'
old = '    if(installed_ && !TVPSystemUninitCalled) cleanup("system_uninit", [] { TVPSystemUninit(); });'
new = ('    // [DSH-PATCH-29] diagnostic switch: LILAS_SKIP_UNINIT=1 keeps the engine initialized\n'
       '    // across sessions, so we can tell whether the 2nd-open failure comes from a lossy\n'
       '    // TVPSystemUninit or from TVPSystemInit not being idempotent.\n'
       '    static const bool dshSkipUninit = [] {\n'
       '        const char *v = std::getenv("LILAS_SKIP_UNINIT");\n'
       '        return v && v[0] == 49;\n'
       '    }();\n'
       '    if(dshSkipUninit) spdlog::warn("SHINKI_EMU_KRKR_DBG DSH-PATCH-29 skipping TVPSystemUninit (LILAS_SKIP_UNINIT=1)");\n'
       '    if(installed_ && !TVPSystemUninitCalled && !dshSkipUninit) cleanup("system_uninit", [] { TVPSystemUninit(); });')
assert t.count(old) == 1, ("anchor", t.count(old))
t = t.replace(old, new, 1)
if '#include <cstdlib>' not in t:
    t = t.replace(inc, '#include <cstdlib>\n' + inc, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched skip-uninit diagnostic: DSH-PATCH-29")
PY_DSH29
grep -q 'DSH-PATCH-29' "${SRC_DIR}/shinki/native/NativeSession.cpp" || { echo "::error::[DSH-PATCH-29] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-29 (skip-uninit diagnostic)"

# [DSH-PATCH-30 20261209] experiment: VM-only teardown switch
python3 - "${SRC_DIR}/shinki/native/NativeSession.cpp" << 'PY_DSH30'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
old = ('    if(installed_ && !TVPSystemUninitCalled && !dshSkipUninit) cleanup("system_uninit", [] { TVPSystemUninit(); });')
new = ('    // [DSH-PATCH-30] optional VM-only teardown: keep the system alive, destroy just the TJS VM.\n'
       '    static const bool dshVmOnly = [] {\n'
       '        const char *v = std::getenv("LILAS_UNINIT_VM_ONLY");\n'
       '        return v && v[0] == 49;\n'
       '    }();\n'
       '    if(installed_ && !TVPSystemUninitCalled && !dshSkipUninit) {\n'
       '        if(dshVmOnly) {\n'
       '            spdlog::warn("SHINKI_EMU_KRKR_DBG DSH-PATCH-30 VM-only teardown (LILAS_UNINIT_VM_ONLY=1)");\n'
       '            cleanup("vm_uninit", [] { TVPUninitScriptEngine(); });\n'
       '        } else {\n'
       '            cleanup("system_uninit", [] { TVPSystemUninit(); });\n'
       '        }\n'
       '    }')
assert t.count(old) == 1, ("anchor", t.count(old))
t = t.replace(old, new, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched VM-only teardown: DSH-PATCH-30")
PY_DSH30
grep -q 'DSH-PATCH-30' "${SRC_DIR}/shinki/native/NativeSession.cpp" || { echo "::error::[DSH-PATCH-30] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-30 (VM-only teardown)"

# [DSH-PATCH-31 20261209] clear the at-exit registry at session start (no duplicate handlers)
# [DSH-PATCH-75 20261211] REVERTED the clear() below: the premise was wrong. All 30
# at-exit handlers are registered once by static construction at load time; no
# session ever registers its own, so clearing the registry at boot destroyed every
# teardown from session 2 on (orphaned event queue / timer list / windows / audio
# streams). The #31 comment lines are kept verbatim as history and because #36
# anchors on the first one. Verified by the #74 lifecycle probe (LOOP3).
python3 - "${SRC_DIR}/cpp/core/base/SysInitIntf.cpp" << 'PY_DSH31'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
old = ('void TVPBeginSystemSession() {\n'
       '    // Called before any VM/configuration initialization, after the previous\n'
       '    // session has joined its producers and released its application.\n'
       '    TVPSystemUninitCalled = false;\n'
       '}')
new = ('void TVPBeginSystemSession() {\n'
       '    // Called before any VM/configuration initialization, after the previous\n'
       '    // session has joined its producers and released its application.\n'
       '    TVPSystemUninitCalled = false;\n'
       '    // [DSH-PATCH-31] Each session registers its own at-exit handlers during init.\n'
       '    // Keeping the previous session\'s entries makes them run twice and doubles every\n'
       '    // teardown (double free), which corrupts the engine on the second boot.\n'
       '    // [DSH-PATCH-75] WRONG (see header): the 30 handlers are static-constructed once\n'
       '    // at load; nothing re-registers per session, and every handler is idempotent\n'
       '    // (null-guarded delete / clear / lazy re-init) except Susie, whose list is\n'
       '    // always empty on iOS. The registry is now kept across sessions so that\n'
       '    // TVPSystemUninit() runs all 30 teardowns every session.\n'
       '}')
assert t.count(old) == 1, ("anchor", t.count(old))
t = t.replace(old, new, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched at-exit registry reset: DSH-PATCH-31 (clear reverted by DSH-PATCH-75)")
PY_DSH31
grep -q 'DSH-PATCH-31' "${SRC_DIR}/cpp/core/base/SysInitIntf.cpp" || { echo "::error::[DSH-PATCH-31] not applied" >&2; exit 1; }
grep -q 'DSH-PATCH-75' "${SRC_DIR}/cpp/core/base/SysInitIntf.cpp" || { echo "::error::[DSH-PATCH-75] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-31 (at-exit registry reset -- clear() REVERTED by DSH-PATCH-75, registry kept)"

# [DSH-PATCH-32 20261209] allow audio re-init per session
python3 - "${SRC_DIR}/cpp/core/sound/win32/WaveImpl.cpp" << 'PY_DSH32'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
old = ('static void TVPInitDirectSound()\n'
       '{\n'
       '    TVPInitSoundOptions();\n'
       '\n'
       '    if(TVPDirectSound) return;\n'
       '    if(TVPDirectSoundShutdown) return;\n')
new = ('static void TVPInitDirectSound()\n'
       '{\n'
       '    TVPInitSoundOptions();\n'
       '\n'
       '    if(TVPDirectSound) return;\n'
       '    // [DSH-PATCH-32] the shutdown flag is process-wide (set by the at-exit handler),\n'
       '    // so a second session would silently skip audio init and later crash in\n'
       '    // WaveSoundBuffer::Open. A fresh session asking for init means we may re-open it.\n'
       '    TVPDirectSoundShutdown = false;\n')
assert t.count(old) == 1, ("anchor", t.count(old))
t = t.replace(old, new, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched audio re-init: DSH-PATCH-32")
PY_DSH32
grep -q 'DSH-PATCH-32' "${SRC_DIR}/cpp/core/sound/win32/WaveImpl.cpp" || { echo "::error::[DSH-PATCH-32] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-32 (audio re-init)"

# [DSH-PATCH-35 20261209] instrumentation inside tTVPApplication::Run()
python3 - "${SRC_DIR}/cpp/core/environ/Application.cpp" << 'PY_DSH35'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
old = ('        //\tTVPBreathe();\n'
       '        ProcessMessages();\n'
       '        if(TVPSystemControl)\n'
       '            TVPSystemControl->SystemWatchTimerTimer();\n')
new = ('        //\tTVPBreathe();\n'
       '        // [DSH-PATCH-35] instrumentation\n'
       '        spdlog::info("DSH-RUN before ProcessMessages sysctl={}", static_cast<const void *>(TVPSystemControl));\n'
       '        ProcessMessages();\n'
       '        spdlog::info("DSH-RUN after ProcessMessages");\n'
       '        if(TVPSystemControl) {\n'
       '            spdlog::info("DSH-RUN before SystemWatchTimerTimer");\n'
       '            TVPSystemControl->SystemWatchTimerTimer();\n'
       '            spdlog::info("DSH-RUN after SystemWatchTimerTimer");\n'
       '        }\n')
assert t.count(old) == 1, ("anchor", t.count(old))
t = t.replace(old, new, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched Run() instrumentation: DSH-PATCH-35")
PY_DSH35
grep -q 'DSH-PATCH-35' "${SRC_DIR}/cpp/core/environ/Application.cpp" || { echo "::error::[DSH-PATCH-35] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-35 (Run instrumentation)"

# [DSH-PATCH-36 20261209] reset window-layer statics per session
python3 - "${SRC_DIR}/cpp/core/visual/WindowIntf.cpp" "${SRC_DIR}/cpp/core/base/SysInitIntf.cpp" << 'PY_DSH36'
import pathlib, sys
win = pathlib.Path(sys.argv[1])
sysinit = pathlib.Path(sys.argv[2])

wt = win.read_text(encoding="utf-8")
anchor = 'static std::vector<tTJSNI_Window *> TVPWindowVector;\n'
add = ('static std::vector<tTJSNI_Window *> TVPWindowVector;\n'
       '// [DSH-PATCH-36] called from TVPBeginSystemSession(): the vector and TVPMainWindow are\n'
       '// process-wide, so a new session must not inherit the previous session\'s (dead) windows.\n'
       'void TVPResetWindowSession() {\n'
       '    TVPWindowVector.clear();\n'
       '    TVPMainWindow = nullptr;\n'
       '}\n')
assert wt.count(anchor) == 1, ("win anchor", wt.count(anchor))
win.write_text(wt.replace(anchor, add, 1), encoding="utf-8")

st = sysinit.read_text(encoding="utf-8")
old = ('    TVPSystemUninitCalled = false;\n'
       '    // [DSH-PATCH-31] Each session registers its own at-exit handlers during init.\n')
new = ('    TVPSystemUninitCalled = false;\n'
       '    // [DSH-PATCH-36] drop window pointers left over from the previous session\n'
       '    extern void TVPResetWindowSession();\n'
       '    TVPResetWindowSession();\n'
       '    // [DSH-PATCH-31] Each session registers its own at-exit handlers during init.\n')
assert st.count(old) == 1, ("sysinit anchor", st.count(old))
sysinit.write_text(st.replace(old, new, 1), encoding="utf-8")
print("[krkr2] Patched window-session reset: DSH-PATCH-36")
PY_DSH36
grep -q 'DSH-PATCH-36' "${SRC_DIR}/cpp/core/visual/WindowIntf.cpp" || { echo "::error::[DSH-PATCH-36] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-36 (window session reset)"


# [DSH-PATCH-38 20261209] log System native-class pointer per session
python3 - "${SRC_DIR}/cpp/core/base/ScriptMgnIntf.cpp" << 'PY_DSH38'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
old = '    registerObject(TJS_W("System"), TVPCreateNativeClass_System());\n'
new = ('    {   // [DSH-PATCH-38] log the class object pointer (see whether it is reused across VMs)\n'
       '        auto *dshSysClass = TVPCreateNativeClass_System();\n'
       '        spdlog::info("SHINKI_EMU_KRKR_DBG DSH-PATCH-38 System class obj={}", static_cast<const void *>(dshSysClass));\n'
       '        registerObject(TJS_W("System"), dshSysClass);\n'
       '    }\n')
assert t.count(old) == 1, ("anchor", t.count(old))
t = t.replace(old, new, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched System class pointer log: DSH-PATCH-38")
PY_DSH38
grep -q 'DSH-PATCH-38' "${SRC_DIR}/cpp/core/base/ScriptMgnIntf.cpp" || { echo "::error::[DSH-PATCH-38] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-38 (System class pointer log)"

# [DSH-PATCH-38b 20261209] persistent pointer trace via stdio (app container file)
python3 - "${SRC_DIR}/cpp/core/base/ScriptMgnIntf.cpp" << 'PY_DSH38B'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
old = '        spdlog::info("SHINKI_EMU_KRKR_DBG DSH-PATCH-38 System class obj={}", static_cast<const void *>(dshSysClass));\n'
new = ('        spdlog::info("SHINKI_EMU_KRKR_DBG DSH-PATCH-38 System class obj={}", static_cast<const void *>(dshSysClass));\n'
       '        // [DSH-PATCH-38b] append to a persistent file (diagnostics log is truncated per session)\n'
       '        if(const char *dshHome = std::getenv("HOME")) {\n'
       '            std::string dshPath = std::string(dshHome) + "/Documents/dsh-system-ptr.log";\n'
       '            if(FILE *dshF = std::fopen(dshPath.c_str(), "a")) {\n'
       '                std::fprintf(dshF, "SystemClass=%p\\n", static_cast<const void *>(dshSysClass));\n'
       '                std::fclose(dshF);\n'
       '            }\n'
       '        }\n')
assert t.count(old) == 1, ("anchor", t.count(old))
t = t.replace(old, new, 1)
for inc in ("#include <cstdio>", "#include <cstdlib>", "#include <string>"):
    if inc not in t:
        lines = t.split("\n")
        for i, l in enumerate(lines):
            if l.startswith("#include"):
                lines.insert(i, inc + " // [DSH-PATCH-38b]")
                break
        t = "\n".join(lines)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched persistent pointer trace: DSH-PATCH-38b")
PY_DSH38B
grep -q 'DSH-PATCH-38b' "${SRC_DIR}/cpp/core/base/ScriptMgnIntf.cpp" || { echo "::error::[DSH-PATCH-38b] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-38b (persistent System pointer trace)"

# [DSH-PATCH-41] ROLLED BACK 2026-12-09
# [DSH-PATCH-42 20261209] dump game storages (proven insertion technique)
python3 - "${SRC_DIR}/shinki/native/NativeSession.cpp" << 'PY_DSH42'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-DUMP-ONCE" in t:
    print("already patched")
    raise SystemExit(0)
tick = "void NativeSession::tick(float seconds) {"
if t.count(tick) != 1:
    raise SystemExit("tick signature count=%d" % t.count(tick))
func = "\n".join([
    "// [DSH-DUMP-ONCE] one-off storage dump for reading the game's own scripts",
    "static void dshDumpStoragesOnce() {",
    "    if(!std::getenv(\"LILAS_DUMP_ONCE\")) return;  // opt-in only",
    "    static int calls = 0;",
    "    if(++calls != 90) return;",
    "    const char *home = std::getenv(\"HOME\");",
    "    const std::string dir = std::string(home ? home : \".\") + \"/Documents/dumped\";",
    "    std::filesystem::create_directories(dir);",
    "    const char *names[] = {\"system/Initialize.tjs\", \"override.tjs\", \"mainwindow.tjs\", \"menus.tjs\"};",
    "    for(const char *n : names) {",
    "        try {",
    "            if(!TVPIsExistentStorage(ttstr(n))) { spdlog::warn(\"SHINKI_EMU_KRKR_DBG DSH-DUMP-ONCE missing {}\", n); continue; }",
    "            tTVPArchive *ar = TVPOpenArchive(TVPProjectDir, false);",
    "            if(!ar) { spdlog::warn(\"SHINKI_EMU_KRKR_DBG DSH-DUMP-ONCE no archive\"); break; }",
    "            tTJSBinaryStream *st = nullptr;",
    "            const std::string wanted = std::string(n);",
    "            for(tjs_uint i = 0; i < ar->GetCount(); ++i) {",
    "                const std::string member = std::string(ar->GetName(i).AsStdString());",
    "                std::string lower = member; for(auto &ch : lower) ch = static_cast<char>(::tolower(static_cast<unsigned char>(ch)));",
    "                std::string lw = wanted; for(auto &ch : lw) ch = static_cast<char>(::tolower(static_cast<unsigned char>(ch)));",
    "                if(lower.size() >= lw.size() && lower.compare(lower.size() - lw.size(), lw.size(), lw) == 0) { st = ar->CreateStreamByIndex(i); break; }",
    "            }",
    "            if(!st) { spdlog::warn(\"SHINKI_EMU_KRKR_DBG DSH-DUMP-ONCE not-in-archive {}\", n); continue; }",
    "            if(!st) { spdlog::warn(\"SHINKI_EMU_KRKR_DBG DSH-DUMP-ONCE open-failed {}\", n); continue; }",
    "            const tjs_uint64 total = st->GetSize();",
    "            std::string data(static_cast<size_t>(total), 0);",
    "            tjs_uint64 done = 0;",
    "            while(done < total) {",
    "                const tjs_uint want = static_cast<tjs_uint>((total - done) > 65536 ? 65536 : (total - done));",
    "                const tjs_uint got = st->Read(&data[static_cast<size_t>(done)], want);",
    "                if(!got) break;",
    "                done += got;",
    "            }",
    "            delete st;",
    "            std::string flat;",
    "            for(const char *q = n; *q; ++q) flat += (*q == '/') ? '_' : *q;",
    "            const std::string path = dir + \"/\" + flat;",
    "            if(FILE *f = std::fopen(path.c_str(), \"wb\")) { std::fwrite(data.data(), 1, data.size(), f); std::fclose(f); }",
    "            spdlog::warn(\"SHINKI_EMU_KRKR_DBG DSH-DUMP-ONCE dumped {} bytes -> {}\", done, path);",
    "        } catch(const std::exception &e) { spdlog::warn(\"SHINKI_EMU_KRKR_DBG DSH-DUMP-ONCE failed {}: {}\", n, e.what()); } catch(...) { spdlog::warn(\"SHINKI_EMU_KRKR_DBG DSH-DUMP-ONCE failed {} (unknown)\", n); }",
    "    }",
    "}",
    "",
])
t = t.replace(tick, func + tick, 1)
t = t.replace(tick, tick + "\n    dshDumpStoragesOnce();", 1)
for inc in ("#include <cstdio>", "#include <filesystem>", "#include \"StorageIntf.h\""):
    if inc not in t:
        lines = t.split("\n")
        for i, l in enumerate(lines):
            if l.startswith("#include"):
                lines.insert(i, inc + " // [DSH-DUMP-ONCE]")
                break
        t = "\n".join(lines)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched one-off storage dump: DSH-DUMP-ONCE")
PY_DSH42
grep -q 'DSH-DUMP-ONCE' "${SRC_DIR}/shinki/native/NativeSession.cpp" || { echo "::error::[DSH-PATCH-42] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-42 (storage dump)"

# [Muse 2026-12-11] 已删除：DSH-PATCH-43（script-global 身份 + debugWindowEnabled 探针）。
# 原因：QK-REVIEW §5 阶段 0 第 1 步明确要求删除 #43；该探针在 NativeSession::tick 热路径上每帧调一次
# dshProbeGlobalOnce()，而它要回答的问题（objthis/global 身份之争）已在 QK-REVIEW §3 定论——是 #46 在
# D52 重写了取值方式，现场未变；M1 改走 spdlog 文件 sink 拿被吞的 startup.tjs 异常，不再需要本探针。
# 探针默认关（LILAS_PROBE_GLOBAL），删的是诊断代码，不改游戏逻辑；如 M1 又需要 global 身份数据，
# 从 git 历史恢复本块即可。被删块原文摘要：python3 heredoc PY_DSH43，向 shinki/native/NativeSession.cpp
# 的 tick() 插 dshProbeGlobalOnce()（calls==5 记一次 env，calls==60 且 LILAS_PROBE_GLOBAL=1 时读
# GetGlobalNoAddRef() 的 debugWindowEnabled 并写 spdlog），随后 grep 校验 'DSH-PROBE-GLOBAL'。

# [DSH-PATCH-45 20261209] file-based probe (log pipeline unreliable, see D45)
# [Muse 2026-12-11] 只读化：8 次 PropSet 写改为 PropGet 读（与 #47 同款只读探针）；门控仍为 LILAS_PROBE_GLOBAL，默认关。
python3 - "${SRC_DIR}/cpp/core/environ/Application.cpp" << 'PY_DSH45'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-PROBE-FILE" in t:
    # [Muse 2026-12-11] 原文：print("probe already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if 'static void dshProbeFile() {' not in t:
        raise SystemExit("DSH-PROBE-FILE present but functional anchor static void dshProbeFile() { missing (stale/partial patch?)")
    print("probe already present (anchor verified)")
    raise SystemExit(0)
anchor = "void tTVPApplication::Run() {\n"
if t.count(anchor) != 1:
    raise SystemExit("Run anchor count=%d" % t.count(anchor))

lines = []
lines.append("// [DSH-PROBE-FILE] write session facts to Documents/dumped/probe.txt")
lines.append("// [Muse 2026-12-11] 只读版：以下 8 次写（global/System 各 4 种 flag）已改为 PropGet 读；")
lines.append("// 读 flag 映射：e1/s1=0，e2/s2=IGNOREPROP，e3/s3=MEMBERMUSTEXIST，e4/s4=MUSTEXIST|IGNOREPROP。")
lines.append("// (spdlog output from this TU never reaches the app log; a plain FILE* does)")
lines.append("static void dshProbeFile() {")
lines.append("    if(!std::getenv(\"LILAS_PROBE_GLOBAL\")) return;")
lines.append("    static int calls = 0;")
lines.append("    ++calls;")
lines.append("    if(calls > 400) return;")
lines.append("    const char *home = std::getenv(\"HOME\");")
lines.append("    const std::string dir = std::string(home ? home : \".\") + \"/Documents/dumped\";")
lines.append("    std::filesystem::create_directories(dir);")
lines.append("    FILE *f = std::fopen((dir + \"/probe.txt\").c_str(), \"a\");")
lines.append("    if(!f) return;")
lines.append("    tTJS *vm = nullptr;")
lines.append("    iTJSDispatch2 *g = nullptr;")
lines.append("    int er = -999, e1 = -1, e2 = -1, e3 = -1, e4 = -1;")
lines.append("    int s1 = -1, s2 = -1, s3 = -1, s4 = -1, has_sys = 0;")
lines.append("    try {")
lines.append("        vm = TVPGetScriptEngine();")
lines.append("        if(vm) g = vm->GetGlobalNoAddRef();")
lines.append("        if(g) {")
lines.append("            tTJSVariant v;")
lines.append("            er = static_cast<int>(g->PropGet(0, TJS_W(\"debugWindowEnabled\"), nullptr, &v, g));")
# [Muse 2026-12-11] 原文：lines.append("            tTJSVariant nv((tjs_int)1);") / 原因：写探针改为只读，待写入的值变量不再需要。
# [Muse 2026-12-11] 原文：e1 = ...(g->PropSet(TJS_MEMBERENSURE, ..., &nv, g)) / 原因：探针写改读，MEMBERENSURE 写模式改为 plain 读（er 列同为 plain 读，两列一致属预期）。
lines.append("            e1 = static_cast<int>(g->PropGet(0, TJS_W(\"debugWindowEnabled\"), nullptr, &v, g));")
# [Muse 2026-12-11] 原文：e2 = ...(g->PropSet(TJS_MEMBERENSURE | TJS_IGNOREPROP, ..., &nv, g)) / 原因：探针写改读，只读 flag 只取 IGNOREPROP。
lines.append("            e2 = static_cast<int>(g->PropGet(TJS_IGNOREPROP, TJS_W(\"debugWindowEnabled\"), nullptr, &v, g));")
# [Muse 2026-12-11] 原文：e3 = ...(g->PropSet(0, ..., &nv, g)) / 原因：探针写改读，plain 写改为 MEMBERMUSTEXIST 读。
lines.append("            e3 = static_cast<int>(g->PropGet(TJS_MEMBERMUSTEXIST, TJS_W(\"debugWindowEnabled\"), nullptr, &v, g));")
# [Muse 2026-12-11] 原文：e4 = ...(g->PropSet(TJS_MEMBERMUSTEXIST, ..., &nv, g)) / 原因：探针写改读，改为 MUSTEXIST|IGNOREPROP 读。
lines.append("            e4 = static_cast<int>(g->PropGet(TJS_MEMBERMUSTEXIST | TJS_IGNOREPROP, TJS_W(\"debugWindowEnabled\"), nullptr, &v, g));")
lines.append("            tTJSVariant sv;")
lines.append("            if(g->PropGet(0, TJS_W(\"System\"), nullptr, &sv, g) == 0) {")
lines.append("                iTJSDispatch2 *sys = sv.AsObjectNoAddRef();")
lines.append("                if(sys) {")
lines.append("                    has_sys = 1;")
# [Muse 2026-12-11] 原文：lines.append("                    tTJSVariant snv((tjs_int)1);") / 原因：写探针改为只读，待写入的值变量不再需要。
# [Muse 2026-12-11] 原文：s1 = ...(sys->PropSet(TJS_MEMBERENSURE, ..., &snv, sys)) / 原因：探针写改读，MEMBERENSURE 写模式改为 plain 读。
lines.append("                    s1 = static_cast<int>(sys->PropGet(0, TJS_W(\"debugWindowEnabled\"), nullptr, &sv, sys));")
# [Muse 2026-12-11] 原文：s2 = ...(sys->PropSet(TJS_MEMBERENSURE | TJS_IGNOREPROP, ..., &snv, sys)) / 原因：探针写改读，只读 flag 只取 IGNOREPROP。
lines.append("                    s2 = static_cast<int>(sys->PropGet(TJS_IGNOREPROP, TJS_W(\"debugWindowEnabled\"), nullptr, &sv, sys));")
# [Muse 2026-12-11] 原文：s3 = ...(sys->PropSet(0, ..., &snv, sys)) / 原因：探针写改读，plain 写改为 MEMBERMUSTEXIST 读。
lines.append("                    s3 = static_cast<int>(sys->PropGet(TJS_MEMBERMUSTEXIST, TJS_W(\"debugWindowEnabled\"), nullptr, &sv, sys));")
# [Muse 2026-12-11] 原文：s4 = ...(sys->PropSet(TJS_MEMBERMUSTEXIST, ..., &snv, sys)) / 原因：探针写改读，改为 MUSTEXIST|IGNOREPROP 读。
lines.append("                    s4 = static_cast<int>(sys->PropGet(TJS_MEMBERMUSTEXIST | TJS_IGNOREPROP, TJS_W(\"debugWindowEnabled\"), nullptr, &sv, sys));")
lines.append("                }")
lines.append("            }")
lines.append("        }")
lines.append("    } catch(...) { er = -1000; }")
# [Muse 2026-12-11] 原文：日志列 ens/ign/pln/mus 对应 4 种写模式 / 原因：改为读后列含义变为 pln/ign/mus/mi（见上文 flag 映射）。
lines.append("    std::fprintf(f, \"run=%d vm=%p global=%p get=%d pln=%d ign=%d mus=%d mi=%d sys=%d/%d/%d/%d/%d\\n\", calls, static_cast<void *>(vm), static_cast<void *>(g), er, e1, e2, e3, e4, has_sys, s1, s2, s3, s4);")
lines.append("    std::fclose(f);")
lines.append("}")
lines.append("")
body = "\n".join(lines) + "\n"

t = t.replace(anchor, body + anchor, 1)
t = t.replace(anchor, anchor + "    dshProbeFile();\n", 1)
for inc in ("#include <cstdio>", "#include <cstdlib>", "#include <filesystem>", '#include "tjs.h"'):
    if inc not in t:
        ls = t.split("\n")
        for i, l in enumerate(ls):
            if l.startswith("#include"):
                ls.insert(i, inc + " // [DSH-PROBE-FILE]")
                break
        t = "\n".join(ls)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched file probe: DSH-PROBE-FILE")
PY_DSH45
grep -q 'DSH-PROBE-FILE' "${SRC_DIR}/cpp/core/environ/Application.cpp" || { echo "::error::[DSH-PATCH-45] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-45 (file probe)"

# [DSH-PATCH-46 20261209] property-write failure probe: real objthis + object fingerprint
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" << 'PY_DSH46'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-PROBE-SETFAIL" in t:
    # [Muse 2026-12-11] 原文：print("setfail probe already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if 'clo.ObjThis ? clo.ObjThis : ra[-1].AsObjectNoAddRef()' not in t:
        raise SystemExit("DSH-PROBE-SETFAIL present but functional anchor clo.ObjThis ? clo.ObjThis : ra[-1].AsObjectNoAddRef() missing (stale/partial patch?)")
    print("setfail probe already present (anchor verified)")
    raise SystemExit(0)
anchor = """        if(TJS_FAILED(hr))
            TJSThrowFrom_tjs_error(
                hr, TJS_GET_VM_REG(DataArea, code[2]).GetString());
"""
if t.count(anchor) != 1:
    raise SystemExit("anchor count=%d" % t.count(anchor))

L = []
# [Muse 2026-12-11] 原文：L.append("        if(TJS_FAILED(hr)) {") / 原因：探针默认关闭，LILAS_PROBE_SETFAIL=1 才写盘，减噪。
L.append("        if(TJS_FAILED(hr) && std::getenv(\"LILAS_PROBE_SETFAIL\")) {")
L.append("            // [DSH-PROBE-SETFAIL] who rejected this write? (plain FILE*; spdlog from this TU is lost)")
L.append("            const char *dshHome = std::getenv(\"HOME\");")
L.append("            std::string dshDir = std::string(dshHome ? dshHome : \".\") + \"/Documents/dumped\";")
L.append("            std::filesystem::create_directories(dshDir);")
L.append("            iTJSDispatch2 *dshObjThis = clo.ObjThis ? clo.ObjThis : ra[-1].AsObjectNoAddRef();")
L.append("            if(FILE *dshF = std::fopen((dshDir + \"/setfail.txt\").c_str(), \"a\")) {")
L.append("                ttstr dshName = TJS_GET_VM_REG(DataArea, code[2]).GetString();")
L.append("                std::fprintf(dshF, \"hr=%d name=%s obj=%p objthis=%p flags=%u\\n\",")
L.append("                    static_cast<int>(hr), dshName.AsStdString().c_str(),")
L.append("                    static_cast<void *>(clo.Object), static_cast<void *>(dshObjThis),")
L.append("                    static_cast<unsigned>(flags));")
L.append("                const tjs_char *dshProbe[] = { TJS_W(\"System\"), TJS_W(\"Scripts\"),")
L.append("                    TJS_W(\"Storages\"), TJS_W(\"Plugins\"), TJS_W(\"KAG\"), TJS_W(\"Window\"),")
L.append("                    TJS_W(\"Layer\"), TJS_W(\"Menu\"), TJS_W(\"Console\"), TJS_W(\"Debug\"),")
L.append("                    TJS_W(\"TVP\"), TJS_W(\"debugWindowEnabled\"), TJS_W(\"inXP3archivePacked\"),")
L.append("                    TJS_W(\"convertMode\") };")
L.append("                std::string dshHits;")
L.append("                if(clo.Object) {")
L.append("                    for(const tjs_char *dshKey : dshProbe) {")
L.append("                        tTJSVariant dshV;")
L.append("                        if(clo.Object->PropGet(0, dshKey, nullptr, &dshV, dshObjThis) == TJS_S_OK) {")
L.append("                            dshHits += ttstr(dshKey).AsStdString();")
L.append("                            dshHits += \",\";")
L.append("                        }")
L.append("                    }")
L.append("                }")
L.append("                std::fprintf(dshF, \"  members=%s\\n\", dshHits.c_str());")
L.append("                std::fclose(dshF);")
L.append("            }")
L.append("        }")
L.append(anchor.rstrip("\n"))
body = "\n".join(L) + "\n"

t = t.replace(anchor, body, 1)
for inc in ("#include <cstdio>", "#include <cstdlib>", "#include <filesystem>", "#include <string>"):
    if inc not in t:
        ls = t.split("\n")
        for i, l in enumerate(ls):
            if l.startswith("#include"):
                ls.insert(i, inc + " // [DSH-PROBE-SETFAIL]")
                break
        t = "\n".join(ls)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched property-write failure probe: DSH-PROBE-SETFAIL")
PY_DSH46
grep -q 'DSH-PROBE-SETFAIL' "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" || { echo "::error::[DSH-PATCH-46] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-46 (setfail probe)"

# [DSH-PATCH-47 20261209] dbgwin probe (READ-ONLY, env-gated): one line per new global
python3 - "${SRC_DIR}/shinki/native/NativeSession.cpp" << 'PY_DSH47'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-PROBE-DBGWIN" in t:
    # [Muse 2026-12-11] 原文：print("dbgwin probe already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if 'static void dshDbgWinProbe() {' not in t:
        raise SystemExit("DSH-PROBE-DBGWIN present but functional anchor static void dshDbgWinProbe() { missing (stale/partial patch?)")
    print("dbgwin probe already present (anchor verified)")
    raise SystemExit(0)

ls = t.split("\n")
last_inc = max(i for i, l in enumerate(ls) if l.lstrip().startswith("#include"))
helper = []
helper.append("")
helper.append("// [DSH-PROBE-DBGWIN] READ-ONLY: never writes or deletes; disabled unless LILAS_PROBE_GLOBAL=1")
helper.append("static void dshDbgWinProbe() {")
helper.append("    if(!std::getenv(\"LILAS_PROBE_GLOBAL\")) return;")
helper.append("    try {")
helper.append("        tTJS *dshVm = TVPGetScriptEngine();")
helper.append("        if(!dshVm) return;")
helper.append("        iTJSDispatch2 *dshG = dshVm->GetGlobalNoAddRef();")
helper.append("        if(!dshG) return;")
helper.append("        static void *dshLastGlobal = nullptr;")
helper.append("        if(dshLastGlobal == static_cast<void *>(dshG)) return;")
helper.append("        dshLastGlobal = static_cast<void *>(dshG);")
helper.append("        const char *dshHome = std::getenv(\"HOME\");")
helper.append("        std::string dshDir = std::string(dshHome ? dshHome : \".\") + \"/Documents/dumped\";")
helper.append("        std::filesystem::create_directories(dshDir);")
helper.append("        FILE *dshF = std::fopen((dshDir + \"/dbgwin.txt\").c_str(), \"a\");")
helper.append("        if(!dshF) return;")
helper.append("        tTJSVariant dshV;")
helper.append("        const tjs_error dshHas = dshG->PropGet(0, TJS_W(\"debugWindowEnabled\"), nullptr, &dshV, dshG);")
helper.append("        tTJSVariant dshMi; int dshHasMi = (int)dshG->PropGet(0, TJS_W(\"MenuItem\"), nullptr, &dshMi, dshG);")
helper.append("        tTJSVariant dshKw; int dshHasKw = (int)dshG->PropGet(0, TJS_W(\"KAGWindow\"), nullptr, &dshKw, dshG);")
helper.append("        std::fprintf(dshF, \"global=%p has=%d type=%d pid=%d MenuItem=%d(ty%d) KAGWindow=%d(ty%d)\\n\",")
helper.append("            static_cast<void *>(dshG), static_cast<int>(dshHas),")
helper.append("            dshHas == TJS_S_OK ? static_cast<int>(dshV.Type()) : -1,")
helper.append("            static_cast<int>(::getpid()), dshHasMi, dshHasMi == 0 ? (int)dshMi.Type() : -1, dshHasKw, dshHasKw == 0 ? (int)dshKw.Type() : -1);")
helper.append("        std::fclose(dshF);")
helper.append("    } catch(...) {")
helper.append("    }")
helper.append("}")
ls = ls[:last_inc + 1] + helper + ls[last_inc + 1:]
t = "\n".join(ls)

anchor = "void NativeSession::tick(float seconds) {"
if t.count(anchor) != 1:
    raise SystemExit("tick anchor count=%d" % t.count(anchor))
t = t.replace(anchor, anchor + "\n    dshDbgWinProbe();", 1)

for inc in ("#include <cstdio>", "#include <cstdlib>", "#include <filesystem>", "#include <string>", "#include <unistd.h>", "#include \"tjs.h\""):
    if inc not in t:
        l2 = t.split("\n")
        for i, l in enumerate(l2):
            if l.lstrip().startswith("#include"):
                l2.insert(i, inc + " // [DSH-PROBE-DBGWIN]")
                break
        t = "\n".join(l2)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched dbgwin probe (read-only): DSH-PROBE-DBGWIN")
PY_DSH47
grep -q 'DSH-PROBE-DBGWIN' "${SRC_DIR}/shinki/native/NativeSession.cpp" || { echo "::error::[DSH-PATCH-47] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-47 (read-only dbgwin probe)"


# [DSH-PATCH-49] ROLLED BACK 2026-12-09: overwriting the stale closure via TJS_IGNOREPROP
# 'succeeds' 305 times (retry_hr=0 x305) and makes initialize.tjs recurse forever, breaking
# even the FIRST entry. Conclusion: forcing the write through defeats the script's own
# re-entry guard; the real defect is per-session script state, not the property itself.


# [DSH-PATCH-50 20261209] count storage script executions (file probe)
python3 - "${SRC_DIR}/cpp/core/base/ScriptMgnIntf.cpp" << 'PY_DSH50'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-EXEC-COUNT" in t:
    # [Muse 2026-12-11] 原文：print("exec counter already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if '/exec.txt' not in t:
        raise SystemExit("DSH-EXEC-COUNT present but functional anchor /exec.txt missing (stale/partial patch?)")
    print("exec counter already present (anchor verified)")
    raise SystemExit(0)
anchor = """        if(!isexpression)
            TVPScriptEngine->ExecScript(buffer, result, context, &shortname);"""
if t.count(anchor) != 1:
    raise SystemExit("anchor count=%d" % t.count(anchor))

L = []
# [Muse 2026-12-11] 原文：L.append("        {") / 原因：探针默认关闭，LILAS_PROBE_EXEC=1 才写盘，减噪。
L.append("        if(std::getenv(\"LILAS_PROBE_EXEC\")) {")
L.append("            // [DSH-EXEC-COUNT] how many times does each storage script run per session?")
L.append("            const char *dshH = std::getenv(\"HOME\");")
L.append("            std::string dshD = std::string(dshH ? dshH : \".\") + \"/Documents/dumped\";")
L.append("            std::filesystem::create_directories(dshD);")
L.append("            static int dshSeq = 0;")
L.append("            ++dshSeq;")
L.append("            if(FILE *dshF = std::fopen((dshD + \"/exec.txt\").c_str(), \"a\")) {")
L.append("                std::string dshHead = buffer.AsStdString();")
L.append("                if(dshHead.size() > 40) dshHead.resize(40);")
L.append("                std::string dshFlat;")
L.append("                for(char c : dshHead) dshFlat += (c == '\\n' || c == '\\r') ? ' ' : c;")
L.append("                std::fprintf(dshF, \"#%d %s  head=%s\\n\", dshSeq,")
L.append("                    shortname.AsStdString().c_str(), dshFlat.c_str());")
L.append("                std::fclose(dshF);")
L.append("            }")
L.append("        }")
L.append(anchor)
body = "\n".join(L) + "\n"

t = t.replace(anchor, body, 1)
for inc in ("#include <cstdio>", "#include <cstdlib>", "#include <filesystem>", "#include <string>"):
    if inc not in t:
        ls = t.split("\n")
        for i, l in enumerate(ls):
            if l.lstrip().startswith("#include"):
                ls.insert(i, inc + " // [DSH-EXEC-COUNT]")
                break
        t = "\n".join(ls)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched exec counter: DSH-EXEC-COUNT")
PY_DSH50
grep -q 'DSH-EXEC-COUNT' "${SRC_DIR}/cpp/core/base/ScriptMgnIntf.cpp" || { echo "::error::[DSH-PATCH-50] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-50 (exec counter)"

# [DSH-PATCH-51 20261209] trace every TVPExecuteStorage call + its resolved path
python3 - "${SRC_DIR}/cpp/core/base/ScriptMgnIntf.cpp" << 'PY_DSH51'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-EXEC-TRACE" in t:
    # [Muse 2026-12-11] 原文：print("exec trace already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if '/exec2.txt' not in t:
        raise SystemExit("DSH-EXEC-TRACE present but functional anchor /exec2.txt missing (stale/partial patch?)")
    print("exec trace already present (anchor verified)")
    raise SystemExit(0)
anchor = """void TVPExecuteStorage(const ttstr &name, iTJSDispatch2 *context,
                       tTJSVariant *result, bool isexpression,
                       const tjs_char *modestr) {
"""
if t.count(anchor) != 1:
    raise SystemExit("anchor count=%d" % t.count(anchor))

L = []
L.append(anchor.rstrip("\n"))
L.append("    // [DSH-EXEC-TRACE] which storage scripts run, in which order, resolved from where")
# [Muse 2026-12-11] 原文：L.append("    {") / 原因：探针默认关闭，LILAS_PROBE_EXEC=1 才写盘（与 #50 共用变量），减噪。
L.append("    if(std::getenv(\"LILAS_PROBE_EXEC\")) {")
L.append("        const char *dshH = std::getenv(\"HOME\");")
L.append("        std::string dshD = std::string(dshH ? dshH : \".\") + \"/Documents/dumped\";")
L.append("        std::filesystem::create_directories(dshD);")
L.append("        static int dshSeq = 0;")
L.append("        ++dshSeq;")
L.append("        if(FILE *dshF = std::fopen((dshD + \"/exec2.txt\").c_str(), \"a\")) {")
L.append("            ttstr dshPlace;")
L.append("            try { dshPlace = TVPSearchPlacedPath(name); } catch(...) { }")
L.append("            std::fprintf(dshF, \"#%d %s context=%p expr=%d place=%s\\n\", dshSeq,")
L.append("                name.AsStdString().c_str(), static_cast<void *>(context),")
L.append("                isexpression ? 1 : 0,")
L.append("                ttstr(dshPlace).AsStdString().c_str());")
L.append("            std::fclose(dshF);")
L.append("        }")
L.append("    }")
body = "\n".join(L) + "\n"

t = t.replace(anchor, body, 1)
for inc in ("#include <cstdio>", "#include <cstdlib>", "#include <filesystem>", "#include <string>"):
    if inc not in t:
        ls = t.split("\n")
        for i, l in enumerate(ls):
            if l.lstrip().startswith("#include"):
                ls.insert(i, inc + " // [DSH-EXEC-TRACE]")
                break
        t = "\n".join(ls)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched exec trace (with place): DSH-EXEC-TRACE")
PY_DSH51
grep -q 'DSH-EXEC-TRACE' "${SRC_DIR}/cpp/core/base/ScriptMgnIntf.cpp" || { echo "::error::[DSH-PATCH-51] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-51 (exec trace)"


# [DSH-PATCH-52 20261209] inline dump of the swallowed startup.tjs error (minimal surface)
python3 - "${SRC_DIR}/cpp/core/base/ScriptMgnIntf.cpp" << 'PY_DSH52'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-ERR-DUMP" in t:
    # [Muse 2026-12-11] 原文：print("startup error dump already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if '/startup_error.txt' not in t:
        raise SystemExit("DSH-ERR-DUMP present but functional anchor /startup_error.txt missing (stale/partial patch?)")
    print("startup error dump already present (anchor verified)")
    raise SystemExit(0)
anchor = """            spdlog::warn("SHINKI_EMU_KRKR_DBG startup.tjs threw scriptErr={} trace={}",
                ex.getMessage().AsStdString(), ex.GetTrace().AsStdString());"""
if t.count(anchor) != 1:
    raise SystemExit("anchor count=%d" % t.count(anchor))

ins = "\n".join([
    anchor,
    '            { // [DSH-ERR-DUMP] 只写文件，不改控制流',
    '                const char *dshH = std::getenv("HOME");',
    '                std::string dshD = std::string(dshH ? dshH : ".") + "/Documents/dumped";',
    '                std::filesystem::create_directories(dshD);',
    '                if(FILE *dshF = std::fopen((dshD + "/startup_error.txt").c_str(), "a")) {',
    '                    std::fprintf(dshF, "[scriptErr] pid=%d\\nmsg=%s\\ntrace=%s\\n",',
    '                        static_cast<int>(::getpid()),',
    '                        ex.getMessage().AsStdString().c_str(),',
    '                        ex.GetTrace().AsStdString().c_str());',
    '                    std::fclose(dshF);',
    '                }',
    '            }',
])
t = t.replace(anchor, ins, 1)
for inc in ("#include <cstdio>", "#include <cstdlib>", "#include <filesystem>", "#include <string>", "#include <unistd.h>"):
    if inc not in t:
        l2 = t.split("\n")
        for i, l in enumerate(l2):
            if l.lstrip().startswith("#include"):
                l2.insert(i, inc + " // [DSH-ERR-DUMP]")
                break
        t = "\n".join(l2)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched startup error dump (inline): DSH-ERR-DUMP")
PY_DSH52
grep -q 'DSH-ERR-DUMP' "${SRC_DIR}/cpp/core/base/ScriptMgnIntf.cpp" || { echo "::error::[DSH-PATCH-52] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-52 (startup error dump)"

# [DSH-PATCH-65 20261210] MenuItem read trace: ip + register type/object
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" << 'PY_DSH65'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-MENU-IP-READ" in t:
    # [Muse 2026-12-11] 原文：print("menu-ip probe already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if '/menuread.txt' not in t:
        raise SystemExit("DSH-MENU-IP-READ present but functional anchor /menuread.txt missing (stale/partial patch?)")
    print("menu-ip probe already present (anchor verified)")
    raise SystemExit(0)
anchor = """        tTJSVariantClosure clo = ra_code2->AsObjectClosureNoAddRef();
        tTJSVariant *name = TJS_GET_VM_REG_ADDR(DataArea, code[3]);
"""
if t.count(anchor) != 1:
    raise SystemExit("anchor count=%d" % t.count(anchor))
# [Muse 2026-12-11] 原文：if(dshMn.AsStdString() == "MenuItem") {（无条件写盘） / 原因：探针默认关闭，LILAS_PROBE_MENUIP=1 才写盘，减噪。
ins = '        // [DSH-MENU-IP-READ] ip + register state for every MenuItem read\n        {\n            ttstr dshMn(name->GetString());\n            if(dshMn.AsStdString() == "MenuItem" && std::getenv("LILAS_PROBE_MENUIP")) {\n                const char *dshH = std::getenv("HOME");\n                std::string dshD = std::string(dshH ? dshH : ".") + "/Documents/dumped";\n                std::filesystem::create_directories(dshD);\n                if(FILE *dshF = std::fopen((dshD + "/menuread.txt").c_str(), "a")) {\n                    std::fprintf(dshF, "ip=%ld c2=%d ty=%d obj=%p ctx=%p ",\n                        static_cast<long>(code - CodeArea), code[2],\n                        static_cast<int>(ra_code2->Type()), static_cast<void *>(clo.Object),\n                        static_cast<const void *>(this));\n                    std::fputc(10, dshF);\n                    std::fclose(dshF);\n                }\n            }\n        }\n' + "\n"
t = t.replace(anchor, anchor + ins, 1)
# [Muse 2026-12-11] 原文：此处无 include 补齐 / 原因：门控新增 std::getenv 需 <cstdlib>，此前靠其它补丁顺带引入，现改为自给自足。
for inc in ("#include <cstdio>", "#include <cstdlib>", "#include <filesystem>", "#include <string>"):
    if inc not in t:
        ls = t.split("\n")
        for i, l in enumerate(ls):
            if l.lstrip().startswith("#include"):
                ls.insert(i, inc + " // [DSH-MENU-IP-READ]")
                break
        t = "\n".join(ls)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched menu-ip probe: DSH-MENU-IP-READ")
PY_DSH65
grep -q 'DSH-MENU-IP-READ' "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" || { echo "::error::[DSH-PATCH-65] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-65 (menu-ip probe)"

# [DSH-PATCH-66 20261210] log calls on a null object (unique anchor)
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" << 'PY_DSH66'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-NULL-CALL" in t:
    # [Muse 2026-12-11] 原文：print("null-call probe already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if '/nullcall.txt' not in t:
        raise SystemExit("DSH-NULL-CALL present but functional anchor /nullcall.txt missing (stale/partial patch?)")
    print("null-call probe already present (anchor verified)")
    raise SystemExit(0)
anchor = """        TJS_BEGIN_FUNC_CALL_ARGS(code + 3)

        tTJSVariantClosure clo = TJS_GET_VM_REG(ra, code[2]).AsObjectClosure();
        try {"""
if t.count(anchor) != 1:
    raise SystemExit("anchor count=%d" % t.count(anchor))
# [Muse 2026-12-11] 原文：if(clo.Object == nullptr) {（无条件写盘） / 原因：探针默认关闭，LILAS_PROBE_NULLCALL=1 才写盘，减噪。
ins = '        // [DSH-NULL-CALL] calling a method on a null object -> the real crash signal\n        if(clo.Object == nullptr && std::getenv("LILAS_PROBE_NULLCALL")) {\n            const char *dshH = std::getenv("HOME");\n            std::string dshD = std::string(dshH ? dshH : ".") + "/Documents/dumped";\n            std::filesystem::create_directories(dshD);\n            if(FILE *dshF = std::fopen((dshD + "/nullcall.txt").c_str(), "a")) {\n                std::fprintf(dshF, "op=%d ip=%ld objthis=%p ctx=%p ", code[0],\n                    static_cast<long>(code - CodeArea), static_cast<void *>(clo.ObjThis),\n                    static_cast<const void *>(this));\n                std::fputc(10, dshF);\n                std::fclose(dshF);\n            }\n        }\n' + "\n"
new_block = anchor.replace("        try {", ins + "        try {")
t = t.replace(anchor, new_block, 1)
# [Muse 2026-12-11] 原文：此处无 include 补齐 / 原因：门控新增 std::getenv 需 <cstdlib>，此前靠其它补丁顺带引入，现改为自给自足。
for inc in ("#include <cstdio>", "#include <cstdlib>", "#include <filesystem>", "#include <string>"):
    if inc not in t:
        ls = t.split("\n")
        for i, l in enumerate(ls):
            if l.lstrip().startswith("#include"):
                ls.insert(i, inc + " // [DSH-NULL-CALL]")
                break
        t = "\n".join(ls)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched null-call probe: DSH-NULL-CALL")
PY_DSH66
grep -q 'DSH-NULL-CALL' "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" || { echo "::error::[DSH-PATCH-66] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-66 (null-call probe)"

# [DSH-PATCH-67 20261210] trace who throws the null-access error (offset inside the image)
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsVariant.cpp" << 'PY_DSH67'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-NULL-THROW" in t:
    # [Muse 2026-12-11] 原文：print("null-throw probe already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if '/nullthrow.txt' not in t:
        raise SystemExit("DSH-NULL-THROW present but functional anchor /nullthrow.txt missing (stale/partial patch?)")
    print("null-throw probe already present (anchor verified)")
    raise SystemExit(0)
old = "void TJSThrowNullAccess() { TJS_eTJSError(TJSNullAccess); }"
if t.count(old) != 1:
    raise SystemExit("anchor count=%d" % t.count(old))
# [Muse 2026-12-11] 原文：if(dshN < 4) {（无条件写盘） / 原因：探针默认关闭，LILAS_PROBE_NULLTHROW=1 才写盘，减噪。
ins = 'void TJSThrowNullAccess() {\n    // [DSH-NULL-THROW] one-shot: which function is really throwing the null-access error?\n    {\n        static int dshN = 0;\n        if(dshN < 4 && std::getenv("LILAS_PROBE_NULLTHROW")) {\n            ++dshN;\n            const char *dshH = std::getenv("HOME");\n            std::string dshD = std::string(dshH ? dshH : ".") + "/Documents/dumped";\n            std::filesystem::create_directories(dshD);\n            void *dshRet = __builtin_return_address(0);\n            Dl_info dshInfo;\n            unsigned long dshOff = 0;\n            const char *dshSym = "?";\n            if(dladdr(dshRet, &dshInfo)) {\n                if(dshInfo.dli_fbase) dshOff = reinterpret_cast<unsigned long>(dshRet) - reinterpret_cast<unsigned long>(dshInfo.dli_fbase);\n                if(dshInfo.dli_sname) dshSym = dshInfo.dli_sname;\n            }\n            if(FILE *dshF = std::fopen((dshD + "/nullthrow.txt").c_str(), "a")) {\n                std::fprintf(dshF, "throw#%d ret=%p off=0x%lx sym=%s ", dshN, dshRet, dshOff, dshSym);\n                std::fputc(10, dshF);\n                std::fclose(dshF);\n            }\n        }\n    }\n    TJS_eTJSError(TJSNullAccess);\n}'
t = t.replace(old, ins, 1)
for inc in ("#include <cstdio>", "#include <cstdlib>", "#include <filesystem>", "#include <string>", "#include <dlfcn.h>"):
    if inc not in t:
        ls = t.split("\n")
        for i, l in enumerate(ls):
            if l.lstrip().startswith("#include"):
                ls.insert(i, inc + " // [DSH-NULL-THROW]")
                break
        t = "\n".join(ls)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched null-throw trace: DSH-NULL-THROW")
PY_DSH67
grep -q 'DSH-NULL-THROW' "${SRC_DIR}/cpp/core/tjs2/tjsVariant.cpp" || { echo "::error::[DSH-PATCH-67] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-67 (null-throw trace)"

# [DSH-PATCH-68 20261210] log failing property reads (hr/member/obj/objthis/ip)
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" << 'PY_DSH68'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-READ-FAIL" in t:
    # [Muse 2026-12-11] 原文：print("read-fail probe already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if '/readfail.txt' not in t:
        raise SystemExit("DSH-READ-FAIL present but functional anchor /readfail.txt missing (stale/partial patch?)")
    print("read-fail probe already present (anchor verified)")
    raise SystemExit(0)
anchor = """        tjs_error hr =
            clo.PropGet(flags, name->GetString(), name->GetHint(),
                        TJS_GET_VM_REG_ADDR(ra, code[1]),
                        clo.ObjThis ? clo.ObjThis : ra[-1].AsObjectNoAddRef());
"""
if t.count(anchor) != 1:
    raise SystemExit("anchor count=%d" % t.count(anchor))
# [Muse 2026-12-11] 原文：if(TJS_FAILED(hr)) {（无条件写盘） / 原因：探针默认关闭，LILAS_PROBE_NULLREAD=1 才写盘（与 #53 共用变量），减噪。
ins = '        if(TJS_FAILED(hr) && std::getenv("LILAS_PROBE_NULLREAD")) {\n            // [DSH-READ-FAIL] which member read failed, on which object?\n            const char *dshH = std::getenv("HOME");\n            std::string dshD = std::string(dshH ? dshH : ".") + "/Documents/dumped";\n            std::filesystem::create_directories(dshD);\n            if(FILE *dshF = std::fopen((dshD + "/readfail.txt").c_str(), "a")) {\n                std::fprintf(dshF, "hr=%d member=%s obj=%p objthis=%p ip=%ld ty=%d ", static_cast<int>(hr),\n                    ttstr(name->GetString()).AsStdString().c_str(), static_cast<void *>(clo.Object),\n                    static_cast<void *>(clo.ObjThis), static_cast<long>(code - CodeArea),\n                    static_cast<int>(ra_code2->Type()));\n                std::fputc(10, dshF);\n                std::fclose(dshF);\n            }\n        }\n' + "\n"
newblk = anchor + ins
t = t.replace(anchor, newblk, 1)
# [Muse 2026-12-11] 原文：此处无 include 补齐 / 原因：门控新增 std::getenv 需 <cstdlib>，此前靠其它补丁顺带引入，现改为自给自足。
for inc in ("#include <cstdio>", "#include <cstdlib>", "#include <filesystem>", "#include <string>"):
    if inc not in t:
        ls = t.split("\n")
        for i, l in enumerate(ls):
            if l.lstrip().startswith("#include"):
                ls.insert(i, inc + " // [DSH-READ-FAIL]")
                break
        t = "\n".join(ls)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched read-fail probe: DSH-READ-FAIL")
PY_DSH68
grep -q 'DSH-READ-FAIL' "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" || { echo "::error::[DSH-PATCH-68] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-68 (read-fail probe)"

# [DSH-PATCH-69 20261210] null frame slot + global-name read -> resolve against global
# [Muse 2026-12-11] 保留：删掉则 ShortCutInitialPadKeyMap 在 ip=2 又读不到（0.2.2 失败点）；语义代价：空帧槽读任何同名全局都会落到 global，可能掩盖未初始化局部量——触发条件窄，暂留。
# [Muse 2026-12-13] 更正上行注释：原写「code[2]<0 且 tvtNull」有误，Type()==1 是 tvtObject（真对象）不是 null；#69 原条件因此过宽，已由 #72 加 clo.Object==nullptr 空门收窄。
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" << 'PY_DSH69'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-GLOBAL-FALLBACK" in t:
    # [Muse 2026-12-11] 原文：print("global fallback already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if '/globalfb.txt' not in t:
        raise SystemExit("DSH-GLOBAL-FALLBACK present but functional anchor /globalfb.txt missing (stale/partial patch?)")
    print("global fallback already present (anchor verified)")
    raise SystemExit(0)
anchor = """        tjs_error hr =
            clo.PropGet(flags, name->GetString(), name->GetHint(),
                        TJS_GET_VM_REG_ADDR(ra, code[1]),
                        clo.ObjThis ? clo.ObjThis : ra[-1].AsObjectNoAddRef());
"""
if t.count(anchor) != 1:
    raise SystemExit("anchor count=%d" % t.count(anchor))
ins = '        // [DSH-GLOBAL-FALLBACK] a null frame slot (%-N) reading a global name must resolve\n        // against the global object, not NULLACCESS (see D72: ShortCutInitialPadKeyMap).\n        if(code[2] < 0 && static_cast<int>(ra_code2->Type()) == 1) {\n            iTJSDispatch2 *dshGb = Block->GetTJS()->GetGlobalNoAddRef();\n            if(dshGb) {\n                clo.Object = dshGb;\n                if(!clo.ObjThis) clo.ObjThis = dshGb;\n                const char *dshH = std::getenv("HOME");\n                std::string dshD = std::string(dshH ? dshH : ".") + "/Documents/dumped";\n                std::filesystem::create_directories(dshD);\n                if(FILE *dshF = std::fopen((dshD + "/globalfb.txt").c_str(), "a")) {\n                    std::fprintf(dshF, "global-fallback member=%s reg=%d ip=%ld ",\n                        ttstr(name->GetString()).AsStdString().c_str(), code[2],\n                        static_cast<long>(code - CodeArea));\n                    std::fputc(10, dshF);\n                    std::fclose(dshF);\n                }\n            }\n        }\n' + "\n"
t = t.replace(anchor, ins + anchor, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched global fallback: DSH-GLOBAL-FALLBACK")
PY_DSH69
grep -q 'DSH-GLOBAL-FALLBACK' "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" || { echo "::error::[DSH-PATCH-69] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-69 (global fallback)"
# [DSH-PATCH-72 20261211] null-gate for #69 (root cause of .count ip=741)
# Root cause (proven by full tjs2dec disassembly of all 248 game .tjs + #71 probe):
#   system/Initiallze.tjs top-level builds `new Array()` of 25 archive names into
#   local %-4, then loops `for (i=0; i < %-4.count; i++) Storages.addArchive(%-4[i])`.
#   The .count read is ip=741: `gpd %1, %-4.*73 // count` (probe code2=-80 is the
#   same register in byte units: %-4 * sizeof(tTJSVariant)=20 -> -80; ty=1 is tvtObject).
#   %-4 holds the real Array (native `count` exists, tjsArray.cpp:988), but #69's
#   condition (code[2]<0 && Type()==1) fired on ANY object in a negative slot and
#   replaced it with global -> global has no `count` -> hr=-1001 -> startup fails.
#   #69's own log line `member=count reg=-80 ip=741` is the record of it firing here.
# Fix (one condition, nothing else): only redirect when the slot really holds no
#   object (clo.Object == nullptr). Real objects keep their own members.
#   %-2 proxy reads are unaffected: tTJSObjectProxy::PropGet already falls back to
#   global on MEMBERNOTFOUND, so #69's redirect was a no-op for them.
# Rollback: delete this block (the build re-applies from a clean checkout, so
#   removing it restores #69's original condition exactly) and rebuild.
# Verification: after rebuild, dumped/globalfb.txt must NOT contain
#   `member=count reg=-80 ip=741`, and the game must proceed past Initiallze.tjs:741.
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" << 'PY_DSH72'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-PATCH-72" in t:
    if "clo.Object == nullptr) {" not in t:
        raise SystemExit("DSH-PATCH-72 present but null-gate condition missing (stale/partial patch?)")
    print("null-gate already present (anchor verified)")
    raise SystemExit(0)
anchor = "        if(code[2] < 0 && static_cast<int>(ra_code2->Type()) == 1) {"
if t.count(anchor) != 1:
    raise SystemExit("anchor count=%d" % t.count(anchor))
new = "\n".join([
    "        // [DSH-PATCH-72] null-gate for #69: only a slot that really holds no object",
    "        // may fall back to global; a real object (e.g. Initiallze.tjs:741 %-4 Array)",
    "        // must keep its own members (Array has native `count`.)",
    "        if(code[2] < 0 && static_cast<int>(ra_code2->Type()) == 1 && clo.Object == nullptr) {",
])
t = t.replace(anchor, new, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched global fallback null-gate: DSH-PATCH-72")
PY_DSH72
grep -q 'DSH-PATCH-72' "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" || { echo "::error::[DSH-PATCH-72] not applied" >&2; exit 1; }
grep -q 'clo.Object == nullptr) {' "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" || { echo "::error::[DSH-PATCH-72] null-gate condition missing" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-72 (global fallback null-gate)"

# [DSH-PATCH-73 20261211] finalizer must not throw out of a destruction path
# Root cause (proven by tjs2dec disassembly of system/Menus.tjs + engine dump):
#   menus.tjs KAGMenuItem.finalize (object 5) is:
#     00000000 deld %0, %-2.*0  // "owner"
#     00000004 deld %0, %-2.*1  // "command"
#     00000008 global %1
#     00000010 gpd %2, %1.*2   // "MenuItem"
#     00000014 calld %0, %2.*3(...)  // "finalize"
#   In session 2, a session-1 KAGMenuItem is released while session-2 startup
#   is inside KAGWindow_createMyMenus, so BeforeDestruction -> _Finalize ->
#   this script finalize runs. Its Block belongs to session 1's TJS instance,
#   whose Global was released at stop (VM_GLOBAL = Block->GetTJS()->
#   GetGlobalNoAddRef() == null), so `global %1` yields null and the gpd at
#   ip=10 throws "Accessing to nullptr object" (eTJSError via TJSThrowNullAccess).
#   The throw propagates through createMyMenus -> startup fails with status=7.
#   Session 1 has no such release during startup, so it succeeds.
# Fix (one catch, nothing else): a script finalizer runs on a destruction path;
#   its TJS errors must not escape into the unrelated frame that triggered the
#   release, and must not skip the native Invalidate/DeleteAllMembers below.
#   Catch eTJS (base of eTJSError/eTJSScriptException/eTJSVariantError) next to
#   the existing eTJSSilent catch. Non-TJS exceptions still propagate.
#   The dead-session finalizer cannot do anything meaningful anyway (any
#   `global` access is null); swallowing its error loses nothing.
# Rollback: delete this block (the build re-applies from a clean checkout) and rebuild.
# Verification: after rebuild, REOPEN_LOOP=1 session 2 must open() OK; the
#   session-1 behaviour is unchanged (no finalizer runs during its startup).
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsObject.cpp" << 'PY_DSH73'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-PATCH-73" in t:
    if "catch(const eTJS &)" not in t:
        raise SystemExit("DSH-PATCH-73 present but eTJS catch missing (stale/partial patch?)")
    print("finalizer eTJS catch already present (anchor verified)")
    raise SystemExit(0)
anchor = """            } catch(const eTJSSilent &) {
                // VM cancellation stops script finalizers, not native ownership
                // teardown. Every native instance still receives Invalidate.
            }"""
if t.count(anchor) != 1:
    raise SystemExit("anchor count=%d" % t.count(anchor))
new = """            } catch(const eTJSSilent &) {
                // VM cancellation stops script finalizers, not native ownership
                // teardown. Every native instance still receives Invalidate.
            } catch(const eTJS &) {
                // [DSH-PATCH-73] a script finalizer must not throw out of a
                // destruction path: the exception would abort whatever TJS frame
                // happened to trigger the release, and skip the native
                // Invalidate/DeleteAllMembers below. Swallow TJS errors here;
                // a dead-session finalizer (global==null) cannot do anything
                // meaningful anyway.
            }"""
t = t.replace(anchor, new, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched finalizer exception guard: DSH-PATCH-73")
PY_DSH73
grep -q 'DSH-PATCH-73' "${SRC_DIR}/cpp/core/tjs2/tjsObject.cpp" || { echo "::error::[DSH-PATCH-73] not applied" >&2; exit 1; }
grep -q 'catch(const eTJS &)' "${SRC_DIR}/cpp/core/tjs2/tjsObject.cpp" || { echo "::error::[DSH-PATCH-73] eTJS catch missing" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-73 (finalizer exception guard)"

# [DSH-PATCH-76 20261211] never run a dead session's script finalizer;
#   TJSGetExceptionObject must not deref a null global
# [Muse 2026-12-11] 真机闪退（Yi 2026-12-11 16:03，iPhone，《天使纷扰》0.2.3）：
#   两种退出方式（宿主菜单 stop / 游戏内退出后返回游戏库）再进都 SIGSEGV。
#   栈：TJSGetExceptionObject <- ExecuteCodeInTryBlock <- ... <-
#   tTJSCustomObject::Finalize <- Invalidate <- tTJSNI_BaseMenuItem::Invalidate
#   （嵌套）<- BeforeDestruction <- Release <- WindowMenuProperty::PropGet
#   （新一局建菜单读 Window.menu 时释放旧菜单树）。
# 机制（读源码确认）：
#   1. 旧会话 KAGMenuItem 的脚本 finalize 属于已死的 TJS 实例，Global 已在
#      stop 时释放，`global %1` 为 null，读 MenuItem 抛 eTJS。#73 的 catch
#      只能接住抛出来的异常；但若抛错点在 try 块内且带异常变量
#      （exobjreg != 0），ExecuteCodeInTryBlock 先调 TJSGetExceptionObject
#      构造 Exception 对象——它 `global = tjs->GetGlobalNoAddRef()` 后无
#      空检查直接 `global->PropGet(...)`，死会话 global==nullptr 直接段错误，
#      catch 根本来不及。模拟器 CafeStella 的 finalize 帧没有带异常变量的
#      try 块，所以 237~1185 次都只抛 C++ 异常被 #73 接住、LOOP5 通过；
#      《天使纷扰》的 finalize 路径有 try 块，真机就崩在构造异常对象里。
#   2. 对象本身没有 owner TJS 指针；finalize 成员是闭包，其 Object 是
#      tTJSInterCodeContext，GetBlock()->GetTJS()->GetGlobalNoAddRef()
#      为 null 即死会话。类实例化时 ExecuteAsFunction(dsp) 把方法赋为
#      实例成员，所以 Find(finalize_name) 能定位该闭包。
# 修复（两处，互为双保险）：
#   A. tTJSCustomObject::Finalize()：finalize 闭包属于死会话时直接跳过脚本
#      finalize，只跑原生 Invalidate/DeleteAllMembers。死会话 finalizer
#      本来什么都做不了（global 为 null），跳过不丢语义，还消掉成百上千条
#      异常转储。原生 finalize（闭包不是 InterCodeContext）不受影响。
#   B. TJSGetExceptionObject：global 为 null 时抛可捕获的
#      eTJSError(TJSExceptionNotFound)（与原有 PropGet 失败路径一致），
#      不再解引用空指针。覆盖其他死会话脚本执行路径（如事件派发）。
#   #73 的 catch 保留。
# Rollback: delete this block (the build re-applies from a clean checkout) and rebuild.
# Verification: simulator LOOP5 6/6 with finalize exception dumps gone or
#   near-zero in session 2+ (was ~237+ per session); device re-test by Yi.
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsObject.cpp" "${SRC_DIR}/cpp/core/tjs2/tjsError.cpp" << 'PY_DSH76'
import pathlib, sys
p_obj = pathlib.Path(sys.argv[1])
p_err = pathlib.Path(sys.argv[2])
t = p_obj.read_text(encoding="utf-8")
e = p_err.read_text(encoding="utf-8")
if "DSH-PATCH-76" in t or "DSH-PATCH-76" in e:
    if "dshDeadSessionFinalizer" not in t or "DSH-PATCH-76" not in e:
        raise SystemExit("DSH-PATCH-76 present but incomplete (stale/partial patch?)")
    print("dead-session finalizer guard already present (anchor verified)")
    raise SystemExit(0)

# --- A. tjsObject.cpp: include + Finalize guard ---
inc_anchor = '#include "tjsDebug.h"'
if t.count(inc_anchor) != 1:
    raise SystemExit("include anchor count=%d" % t.count(inc_anchor))
t = t.replace(inc_anchor, inc_anchor + '\n#include "tjsScriptBlock.h" // [DSH-PATCH-76] tTJSInterCodeContext/tTJSScriptBlock/tTJS for dead-session check', 1)

anchor = """    void tTJSCustomObject::Finalize() {
        // call this object's "finalize"
        if(CallFinalize) {"""
if t.count(anchor) != 1:
    raise SystemExit("Finalize anchor count=%d" % t.count(anchor))
new = """    void tTJSCustomObject::Finalize() {
        // call this object's "finalize"
        // [DSH-PATCH-76] Skip the script finalizer when it belongs to a dead
        // session: its TJS instance's global was released at stop(), so any
        // `global` access yields null and the finalizer can only throw --
        // and if that throw happens inside a try block, constructing the
        // exception object dereferenced the null global and segfaulted on
        // device (re-entry crash 2026-12-11). The dead finalizer cannot do
        // anything meaningful anyway; native Invalidate/DeleteAllMembers
        // below still run. DSH-PATCH-73's catch stays as a second defence.
        bool dshDeadSessionFinalizer = false;
        if(CallFinalize) {
            tjs_uint32 *dshHint = finalize_name.GetHint();
            if(tTJSSymbolData *dshData =
                   Find(finalize_name.c_str(), dshHint)) {
                // same access as the GetValue macro defined later in this file
                tTJSVariant &dshVal = *((tTJSVariant *)(&(dshData->Value)));
                if(dshVal.Type() == tvtObject) {
                    iTJSDispatch2 *dshObj =
                        dshVal.AsObjectClosureNoAddRef().Object;
                    if(auto *dshCtx =
                           dynamic_cast<tTJSInterCodeContext *>(dshObj)) {
                        tTJSScriptBlock *dshBlock = dshCtx->GetBlock();
                        tTJS *dshOwner =
                            dshBlock ? dshBlock->GetTJS() : nullptr;
                        if(!dshOwner || !dshOwner->GetGlobalNoAddRef())
                            dshDeadSessionFinalizer = true;
                    }
                }
            }
        }
        if(CallFinalize && !dshDeadSessionFinalizer) {"""
t = t.replace(anchor, new, 1)
p_obj.write_text(t, encoding="utf-8")

# --- B. tjsError.cpp: null-global guard in TJSGetExceptionObject ---
e_anchor = """        // retrieve class "Exception" from global
        iTJSDispatch2 *global = tjs->GetGlobalNoAddRef();"""
if e.count(e_anchor) != 1:
    raise SystemExit("TJSGetExceptionObject anchor count=%d" % e.count(e_anchor))
e_new = """        // retrieve class "Exception" from global
        // [DSH-PATCH-76] original: iTJSDispatch2 *global = tjs->GetGlobalNoAddRef();
        // A dead session's TJS instance has no global (released at stop);
        // dereferencing it below segfaulted on device when a previous
        // session's script finalizer threw inside a try block. Fail as a
        // catchable TJS error instead (same as the PropGet failure path).
        iTJSDispatch2 *global = tjs ? tjs->GetGlobalNoAddRef() : nullptr;
        if(!global)
            TJS_eTJSError(TJSExceptionNotFound);"""
e = e.replace(e_anchor, e_new, 1)
p_err.write_text(e, encoding="utf-8")
print("[krkr2] Patched dead-session finalizer guard: DSH-PATCH-76")
PY_DSH76
grep -q 'DSH-PATCH-76' "${SRC_DIR}/cpp/core/tjs2/tjsObject.cpp" || { echo "::error::[DSH-PATCH-76] not applied to tjsObject.cpp" >&2; exit 1; }
grep -q 'dshDeadSessionFinalizer' "${SRC_DIR}/cpp/core/tjs2/tjsObject.cpp" || { echo "::error::[DSH-PATCH-76] Finalize guard missing" >&2; exit 1; }
grep -q 'DSH-PATCH-76' "${SRC_DIR}/cpp/core/tjs2/tjsError.cpp" || { echo "::error::[DSH-PATCH-76] not applied to tjsError.cpp" >&2; exit 1; }
grep -q 'tjs ? tjs->GetGlobalNoAddRef() : nullptr' "${SRC_DIR}/cpp/core/tjs2/tjsError.cpp" || { echo "::error::[DSH-PATCH-76] null-global guard missing" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-76 (dead-session finalizer guard)"

# [DSH-PATCH-74 20261211] lifecycle probe: cross-session survivor snapshot (diagnostic only)
# Why: LOOP5 fails from session 5 with `Accessing to nullptr object` (trace=event).
# The audit says the framework image is never really unloaded (it carries ObjC
# classes) and #31's clear() in TVPBeginSystemSession destroys the at-exit
# registry, so from session 2 on TVPSystemUninit() runs almost no teardown:
# event queue, timer-thread list, windows, continuous handlers, audio streams
# and storage caches survive as orphans whose TJS Global is already released.
# This probe takes one snapshot at the end of each session (STOP: after the 2x
# GC, before TVPSystemUninit) and one after the next session boots (BOOT), so
# the survivor list can be read off the numbers instead of guessed from
# single-point probes. Default OFF: only writes when LILAS_PROBE_LIFECYCLE=1.
# Output: $HOME/Documents/dumped/lifecycle.txt (append, one line per snapshot).
# Rollback: delete this block (clean checkout each build) and rebuild.
# Verification: with LILAS_PROBE_LIFECYCLE=1 + REOPEN_LOOP=3, lifecycle.txt must
# contain STOP/BOOT lines for boots 1..4 with atexit/event/timer/window/audio counts.
python3 - "${SRC_DIR}/cpp/core/base/SysInitIntf.cpp" << 'PY_DSH74A'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-PATCH-74" in t:
    if "TVPGetBeginSystemSessionCount" in t and "TVPGetAtExitHandlerCounts" in t:
        print("lifecycle probe already present (anchor verified)")
        raise SystemExit(0)
    raise SystemExit("DSH-PATCH-74 present but accessors missing (stale/partial patch?)")
old = 'static std::vector<tTVPAtExitInfo> *TVPAtExitInfos = nullptr;\n'
new = ('static std::vector<tTVPAtExitInfo> *TVPAtExitInfos = nullptr;\n'
       '// [DSH-PATCH-74] framework-static boot counter: dlclose() never really unloads\n'
       '// this image (it carries ObjC classes), so this counter must keep incrementing\n'
       '// across sessions; if it ever reads 1 on a re-open, the image really was reloaded.\n'
       'static int dshBeginSystemSessionCount = 0;\n')
assert t.count(old) == 1, ("anchor1", t.count(old))
t = t.replace(old, new, 1)
old = ('    // session has joined its producers and released its application.\n'
       '    TVPSystemUninitCalled = false;\n')
new = ('    // session has joined its producers and released its application.\n'
       '    TVPSystemUninitCalled = false;\n'
       '    ++dshBeginSystemSessionCount; // [DSH-PATCH-74]\n')
assert t.count(old) == 1, ("anchor2", t.count(old))
t = t.replace(old, new, 1)
old = ('void TVPAddAtExitHandler(tjs_int pri, void (*handler)()) {\n'
       '    if(!TVPAtExitInfos)\n'
       '        TVPAtExitInfos = new std::vector<tTVPAtExitInfo>();\n'
       '    TVPAtExitInfos->emplace_back(pri, handler);\n'
       '}\n')
new = (old +
       '\n'
       '//---------------------------------------------------------------------------\n'
       '// [DSH-PATCH-74] lifecycle probe accessors (diagnostic only, no behaviour change)\n'
       'int TVPGetBeginSystemSessionCount() { return dshBeginSystemSessionCount; }\n'
       'void TVPGetAtExitHandlerCounts(int *total, int *prepare, int *shutdown, int *release, int *cleanup) {\n'
       '    int t = 0, p = 0, s = 0, r = 0, c = 0;\n'
       '    if(TVPAtExitInfos) {\n'
       '        for(const auto &entry : *TVPAtExitInfos) {\n'
       '            ++t;\n'
       '            if(entry.Priority < TVP_ATEXIT_PRI_SHUTDOWN) ++p;\n'
       '            else if(entry.Priority < TVP_ATEXIT_PRI_RELEASE) ++s;\n'
       '            else if(entry.Priority < TVP_ATEXIT_PRI_CLEANUP) ++r;\n'
       '            else ++c;\n'
       '        }\n'
       '    }\n'
       '    if(total) *total = t;\n'
       '    if(prepare) *prepare = p;\n'
       '    if(shutdown) *shutdown = s;\n'
       '    if(release) *release = r;\n'
       '    if(cleanup) *cleanup = c;\n'
       '}\n')
assert t.count(old) == 1, ("anchor3", t.count(old))
t = t.replace(old, new, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched lifecycle probe: DSH-PATCH-74 (SysInitIntf)")
PY_DSH74A
grep -q 'TVPGetBeginSystemSessionCount' "${SRC_DIR}/cpp/core/base/SysInitIntf.cpp" || { echo "::error::[DSH-PATCH-74] not applied (SysInitIntf boot counter)" >&2; exit 1; }
grep -q 'TVPGetAtExitHandlerCounts' "${SRC_DIR}/cpp/core/base/SysInitIntf.cpp" || { echo "::error::[DSH-PATCH-74] not applied (SysInitIntf atexit counts)" >&2; exit 1; }
python3 - "${SRC_DIR}/cpp/core/base/EventIntf.cpp" << 'PY_DSH74B'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-PATCH-74" in t:
    if "TVPGetEventQueueCounts" in t and "TVPGetEventQueueTopNames" in t and "TVPGetContinuousHandlerCounts" in t:
        print("lifecycle probe already present (anchor verified)")
        raise SystemExit(0)
    raise SystemExit("DSH-PATCH-74 present but accessors missing (stale/partial patch?)")
for inc in ("#include <map>", "#include <cstdio>"):
    if inc not in t:
        lines = t.split("\n")
        for i, l in enumerate(lines):
            if l.startswith("#include"):
                lines.insert(i, inc + " // [DSH-PATCH-74]")
                break
        t = "\n".join(lines)
old = ('static tTVPAtExit\n'
       '    TVPDestroyContinuousHandlerVectorAtExit(TVP_ATEXIT_PRI_PREPARE,\n'
       '                                            TVPDestroyContinuousHandlerVector);\n')
new = (old +
       '\n'
       '//---------------------------------------------------------------------------\n'
       '// [DSH-PATCH-74] lifecycle probe accessors (diagnostic only, no behaviour change)\n'
       'void TVPGetEventQueueCounts(int *events, int *input, int *winupdate) {\n'
       '    if(events) *events = static_cast<int>(TVPEventQueue.size());\n'
       '    if(input) *input = static_cast<int>(TVPInputEventQueue.size());\n'
       '    if(winupdate) *winupdate = static_cast<int>(TVPWinUpdateEventQueue.size());\n'
       '}\n'
       'void TVPGetEventQueueTopNames(char *buf, std::size_t len) {\n'
       '    if(!buf || len == 0) return;\n'
       '    buf[0] = 0;\n'
       '    std::map<std::string, int> counts;\n'
       '    for(auto *ev : TVPEventQueue) {\n'
       '        if(!ev) continue;\n'
       '        counts[ev->GetEventName().AsStdString()]++;\n'
       '    }\n'
       '    std::vector<std::pair<std::string, int>> ranked(counts.begin(), counts.end());\n'
       '    std::sort(ranked.begin(), ranked.end(), [](const auto &a, const auto &b) { return a.second > b.second; });\n'
       '    std::size_t used = 0;\n'
       '    for(std::size_t i = 0; i < ranked.size() && i < 5; ++i) {\n'
       '        int w = std::snprintf(buf + used, len - used, "%s%s=%d", i ? ";" : "", ranked[i].first.c_str(), ranked[i].second);\n'
       '        if(w < 0 || static_cast<std::size_t>(w) >= len - used) break;\n'
       '        used += static_cast<std::size_t>(w);\n'
       '    }\n'
       '}\n'
       'void TVPGetContinuousHandlerCounts(int *handlers, int *callbacks) {\n'
       '    if(handlers) *handlers = static_cast<int>(TVPContinuousHandlerVector.size());\n'
       '    if(callbacks) *callbacks = static_cast<int>(TVPContinuousEventVector.size());\n'
       '}\n')
assert t.count(old) == 1, ("anchor", t.count(old))
t = t.replace(old, new, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched lifecycle probe: DSH-PATCH-74 (EventIntf)")
PY_DSH74B
grep -q 'TVPGetEventQueueCounts' "${SRC_DIR}/cpp/core/base/EventIntf.cpp" || { echo "::error::[DSH-PATCH-74] not applied (EventIntf queue counts)" >&2; exit 1; }
grep -q 'TVPGetEventQueueTopNames' "${SRC_DIR}/cpp/core/base/EventIntf.cpp" || { echo "::error::[DSH-PATCH-74] not applied (EventIntf top names)" >&2; exit 1; }
grep -q 'TVPGetContinuousHandlerCounts' "${SRC_DIR}/cpp/core/base/EventIntf.cpp" || { echo "::error::[DSH-PATCH-74] not applied (EventIntf continuous counts)" >&2; exit 1; }
python3 - "${SRC_DIR}/cpp/core/utils/impl/TimerImpl.cpp" << 'PY_DSH74C'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-PATCH-74" in t:
    if "DshProbeCounts" in t and "TVPGetTimerThreadCounts" in t:
        print("lifecycle probe already present (anchor verified)")
        raise SystemExit(0)
    raise SystemExit("DSH-PATCH-74 present but accessor missing (stale/partial patch?)")
old = ('    static void Init();\n'
       '\n'
       '    static void Uninit();\n')
new = ('    static void Init();\n'
       '\n'
       '    static void Uninit();\n'
       '\n'
       '    static void DshProbeCounts(int *list, int *pending); // [DSH-PATCH-74]\n')
assert t.count(old) == 1, ("anchor1", t.count(old))
t = t.replace(old, new, 1)
old = ('void tTVPTimerThread::Uninit() {\n'
       '    if(TVPTimerThread) {\n'
       '        delete TVPTimerThread;\n'
       '        TVPTimerThread = nullptr;\n'
       '    }\n'
       '}\n')
new = (old +
       '\n'
       '//---------------------------------------------------------------------------\n'
       '// [DSH-PATCH-74] lifecycle probe accessor (diagnostic only, no behaviour change)\n'
       'void tTVPTimerThread::DshProbeCounts(int *list, int *pending) {\n'
       '    if(!TVPTimerThread) {\n'
       '        if(list) *list = -1;\n'
       '        if(pending) *pending = -1;\n'
       '        return;\n'
       '    }\n'
       '    tTJSCriticalSectionHolder holder(TVPTimerThread->TVPTimerCS);\n'
       '    if(list) *list = static_cast<int>(TVPTimerThread->List.size());\n'
       '    if(pending) *pending = static_cast<int>(TVPTimerThread->Pending.size());\n'
       '}\n'
       'void TVPGetTimerThreadCounts(int *list, int *pending) {\n'
       '    tTVPTimerThread::DshProbeCounts(list, pending);\n'
       '}\n')
assert t.count(old) == 1, ("anchor2", t.count(old))
t = t.replace(old, new, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched lifecycle probe: DSH-PATCH-74 (TimerImpl)")
PY_DSH74C
grep -q 'TVPGetTimerThreadCounts' "${SRC_DIR}/cpp/core/utils/impl/TimerImpl.cpp" || { echo "::error::[DSH-PATCH-74] not applied (TimerImpl)" >&2; exit 1; }
python3 - "${SRC_DIR}/cpp/core/sound/win32/WaveMixer.cpp" << 'PY_DSH74D'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-PATCH-74" in t:
    if "TVPGetAudioRendererStreamState" in t:
        print("lifecycle probe already present (anchor verified)")
        raise SystemExit(0)
    raise SystemExit("DSH-PATCH-74 present but accessor missing (stale/partial patch?)")
old = ('void TVPReleaseAudioRenderer() {\n'
       '    if(!TVPAudioRenderer) return;\n'
       '    if(TVPAudioRenderer->HasStreams()) {\n'
       '        spdlog::warn("SHINKI_EMU_KRKR_AUDIO_RELEASE_LEAKED_STREAMS releasing renderer safely");\n'
       '    }\n'
       '    delete TVPAudioRenderer;\n'
       '    TVPAudioRenderer = nullptr;\n'
       '}\n')
new = (old +
       '\n'
       '//---------------------------------------------------------------------------\n'
       '// [DSH-PATCH-74] lifecycle probe accessor (diagnostic only, no behaviour change)\n'
       '// -1: no renderer (yet/anymore), 0: renderer alive with no streams,\n'
       '// 1: renderer alive with live streams (leaked audio streams).\n'
       'int TVPGetAudioRendererStreamState() {\n'
       '    if(!TVPAudioRenderer) return -1;\n'
       '    return TVPAudioRenderer->HasStreams() ? 1 : 0;\n'
       '}\n')
assert t.count(old) == 1, ("anchor", t.count(old))
t = t.replace(old, new, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched lifecycle probe: DSH-PATCH-74 (WaveMixer)")
PY_DSH74D
grep -q 'TVPGetAudioRendererStreamState' "${SRC_DIR}/cpp/core/sound/win32/WaveMixer.cpp" || { echo "::error::[DSH-PATCH-74] not applied (WaveMixer)" >&2; exit 1; }
python3 - "${SRC_DIR}/shinki/native/NativeSession.cpp" << 'PY_DSH74E'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-PATCH-74" in t:
    if "dshLifecycleDump" in t:
        print("lifecycle probe already present (anchor verified)")
        raise SystemExit(0)
    raise SystemExit("DSH-PATCH-74 present but dump function missing (stale/partial patch?)")
# 0. extern decls MUST stay at global scope (before the namespace opens):
# the accessors are defined in the krkr2 core at global namespace, and an
# extern decl written inside `namespace shinki::krkr` would declare
# shinki::krkr::TVPGet... instead, which does not exist (link error).
old = ('    } catch(...) {\n'
       '    }\n'
       '}\n'
       '\n'
       'namespace shinki::krkr {\n')
new = ('    } catch(...) {\n'
       '    }\n'
       '}\n'
       '\n'
       '// [DSH-PATCH-74] lifecycle probe accessors (defined at global scope in the\n'
       '// krkr2 core; declared here at global scope so the calls below resolve to ::TVPGet...).\n'
       'extern int TVPGetBeginSystemSessionCount();\n'
       'extern void TVPGetAtExitHandlerCounts(int *total, int *prepare, int *shutdown, int *release, int *cleanup);\n'
       'extern void TVPGetEventQueueCounts(int *events, int *input, int *winupdate);\n'
       'extern void TVPGetEventQueueTopNames(char *buf, std::size_t len);\n'
       'extern void TVPGetContinuousHandlerCounts(int *handlers, int *callbacks);\n'
       'extern void TVPGetTimerThreadCounts(int *list, int *pending);\n'
       'extern int TVPGetAudioRendererStreamState();\n'
       'extern tjs_int TVPGetAutoLoadPluginCount();\n'
       '\n'
       'namespace shinki::krkr {\n')
assert t.count(old) == 1, ("anchor0", t.count(old))
t = t.replace(old, new, 1)
# 1. dump function, before NativeSession::tick
old = 'void NativeSession::tick(float seconds) {\n'
new = ('// [DSH-PATCH-74] lifecycle probe: snapshot the cross-session survivors.\n'
       '// STOP = end of a session (after the 2x GC, before TVPSystemUninit);\n'
       '// BOOT = after the next session finished booting. Only runs when\n'
       '// LILAS_PROBE_LIFECYCLE=1; appends one line per snapshot to\n'
       '// $HOME/Documents/dumped/lifecycle.txt. Read-only otherwise.\n'
       'static void dshLifecycleDump(const char *phase) {\n'
       '    if(!std::getenv("LILAS_PROBE_LIFECYCLE")) return;\n'
       '    try {\n'
       '        const char *home = std::getenv("HOME");\n'
       '        std::string dir = std::string(home ? home : ".") + "/Documents/dumped";\n'
       '        std::filesystem::create_directories(dir);\n'
       '        FILE *f = std::fopen((dir + "/lifecycle.txt").c_str(), "a");\n'
       '        if(!f) return;\n'
       '        int boot = TVPGetBeginSystemSessionCount();\n'
       '        int atTotal = 0, atPrep = 0, atShut = 0, atRel = 0, atClean = 0;\n'
       '        TVPGetAtExitHandlerCounts(&atTotal, &atPrep, &atShut, &atRel, &atClean);\n'
       '        int evQ = 0, evIn = 0, evWin = 0;\n'
       '        TVPGetEventQueueCounts(&evQ, &evIn, &evWin);\n'
       '        char topNames[512];\n'
       '        topNames[0] = 0;\n'
       '        TVPGetEventQueueTopNames(topNames, sizeof(topNames));\n'
       '        int contH = 0, contCb = 0;\n'
       '        TVPGetContinuousHandlerCounts(&contH, &contCb);\n'
       '        int tList = 0, tPend = 0;\n'
       '        TVPGetTimerThreadCounts(&tList, &tPend);\n'
       '        int wins = TVPGetWindowCount();\n'
       '        int audio = TVPGetAudioRendererStreamState();\n'
       '        int plugins = TVPGetAutoLoadPluginCount();\n'
       '        std::fprintf(f, "[%s] boot=%d atexit=%d(prep=%d shut=%d rel=%d clean=%d) evq=%d input=%d winupd=%d top={%s} contH=%d contCb=%d timers=list=%d pend=%d wins=%d audio=%d plugins=%d\\n",\n'
       '            phase, boot, atTotal, atPrep, atShut, atRel, atClean, evQ, evIn, evWin, topNames, contH, contCb, tList, tPend, wins, audio, plugins);\n'
       '        std::fclose(f);\n'
       '    } catch(...) {\n'
       '    }\n'
       '}\n'
       'void NativeSession::tick(float seconds) {\n')
assert t.count(old) == 1, ("anchor1", t.count(old))
t = t.replace(old, new, 1)
old = '    if(installed_ && !TVPSystemUninitCalled && !dshSkipUninit) {\n'
new = ('    dshLifecycleDump("STOP"); // [DSH-PATCH-74]\n'
       '    if(installed_ && !TVPSystemUninitCalled && !dshSkipUninit) {\n')
assert t.count(old) == 1, ("anchor2", t.count(old))
t = t.replace(old, new, 1)
old = ('    spdlog::info("SHINKI_EMU_KRKR_NATIVE_READY raster={}x{} stage={}x{} stride={} focused={} renderer={}",\n'
       '        info.width, info.height, info.logical_width, info.logical_height, info.stride,\n'
       '        ::Application->GetActivating(), rm_name ? rm_name : "unknown");\n')
new = (old +
       '    dshLifecycleDump("BOOT"); // [DSH-PATCH-74]\n')
assert t.count(old) == 1, ("anchor3", t.count(old))
t = t.replace(old, new, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched lifecycle probe: DSH-PATCH-74 (NativeSession)")
PY_DSH74E
grep -q 'dshLifecycleDump' "${SRC_DIR}/shinki/native/NativeSession.cpp" || { echo "::error::[DSH-PATCH-74] not applied (NativeSession dump)" >&2; exit 1; }
grep -q 'dshLifecycleDump("STOP")' "${SRC_DIR}/shinki/native/NativeSession.cpp" || { echo "::error::[DSH-PATCH-74] STOP call site missing" >&2; exit 1; }
grep -q 'dshLifecycleDump("BOOT")' "${SRC_DIR}/shinki/native/NativeSession.cpp" || { echo "::error::[DSH-PATCH-74] BOOT call site missing" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-74 (lifecycle probe)"

# [DSH-PATCH-70 20261210] seed an empty ShortCutInitialPadKeyMap (gamepad shim)
# [Muse 2026-12-11] 保留并改为 startup 期白名单循环供给（方案 B 兜底，非根治），见 helper 内注释；.count 链对象身份未定，不列入白名单。
python3 - "${SRC_DIR}/cpp/core/base/ScriptMgnIntf.cpp" << 'PY_DSH70'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "dshEnsurePadKeyMapShim" in t:
    # [Muse 2026-12-11] 原文：print("padmap shim already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if '/padmap_shim.txt' not in t:
        raise SystemExit("dshEnsurePadKeyMapShim present but functional anchor /padmap_shim.txt missing (stale/partial patch?)")
    print("padmap shim already present (anchor verified)")
    raise SystemExit(0)
anchor = """void TVPExecuteStartupScript() {"""
if t.count(anchor) != 1:
    raise SystemExit("anchor count=%d" % t.count(anchor))
# [Muse 2026-12-11] 原文：helper 只给 ShortCutInitialPadKeyMap 一个名字种空 Dictionary（单名直写） /
#   原因：改为 startup 期白名单循环供给（方案 B 兜底，非根治）；对该名字行为等价，白名单逐项列名、禁止 blanket。
#   .count 链对象（createMyMenus 里 gpd %-7.*22 的持有者）身份未定：完整反汇编缺失，%-7 可能是局部量而非全局，
#   名字编不出来，故不列入白名单，待 DSH-PATCH-71（LILAS_PROBE_RA=1）指认后再逐项追加；不要猜 count 初值。
helper = '// [Muse 2026-12-11] startup 期缺失全局白名单供给（方案 B）：只在 TVPExecuteStartupScript() 入口、只对白名单逐项列名的名字生效。\nvoid dshEnsurePadKeyMapShim() {\n    try {\n        if(!TVPScriptEngine) return;\n        iTJSDispatch2 *dshG = TVPScriptEngine->GetGlobalNoAddRef();\n        if(!dshG) return;\n        static const tjs_char *dshWhitelist[] = { TJS_W("ShortCutInitialPadKeyMap") };\n        for(const tjs_char *dshName : dshWhitelist) {\n        tTJSVariant dshCur;\n        if(TJS_SUCCEEDED(dshG->PropGet(0, dshName, nullptr, &dshCur, dshG)) &&\n           static_cast<int>(dshCur.Type()) != 0 && static_cast<int>(dshCur.Type()) != 1) continue;\n        tTJSVariant dshCls;\n        if(TJS_FAILED(dshG->PropGet(0, TJS_W("Dictionary"), nullptr, &dshCls, dshG))) continue;\n        tTJSVariantClosure dshC = dshCls.AsObjectClosureNoAddRef();\n        iTJSDispatch2 *dshDict = nullptr;\n        if(TJS_FAILED(dshC.CreateNew(0, nullptr, nullptr, &dshDict, 0, nullptr, dshG)) || !dshDict) continue;\n        tTJSVariant dshVal(dshDict, dshDict);\n        dshG->PropSet(0, dshName, nullptr, &dshVal, dshG);\n        dshDict->Release();\n        const char *dshH = std::getenv("HOME");\n        std::string dshD = std::string(dshH ? dshH : ".") + "/Documents/dumped";\n        std::filesystem::create_directories(dshD);\n        if(FILE *dshF = std::fopen((dshD + "/padmap_shim.txt").c_str(), "a")) {\n            std::fprintf(dshF, "seeded %s", ttstr(dshName).AsStdString().c_str()); std::fputc(10, dshF); std::fclose(dshF);\n        }\n        } // [Muse 2026-12-11] 白名单 for 循环结束\n    } catch(...) { }\n}\n' + "\n"
t = t.replace(anchor, helper + anchor, 1)
call_anchor = """        ttstr place(TVPSearchPlacedPath(TVPStartupScriptName));"""
if t.count(call_anchor) != 1:
    raise SystemExit("call anchor count=%d" % t.count(call_anchor))
t = t.replace(call_anchor, "        dshEnsurePadKeyMapShim();\n" + call_anchor, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched padmap shim: DSH-PADMAP-SHIM")
PY_DSH70
grep -q 'dshEnsurePadKeyMapShim' "${SRC_DIR}/cpp/core/base/ScriptMgnIntf.cpp" || { echo "::error::[DSH-PATCH-70] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-70 (padmap shim)"



# [DSH-PATCH-53 20261209] log property reads through a NULL object (insert AFTER decls)
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" << 'PY_DSH53'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-NULL-READ" in t:
    # [Muse 2026-12-11] 原文：print("null-read probe already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if '/nullread.txt' not in t:
        raise SystemExit("DSH-NULL-READ present but functional anchor /nullread.txt missing (stale/partial patch?)")
    print("null-read probe already present (anchor verified)")
    raise SystemExit(0)
anchor = """        tTJSVariantClosure clo = ra_code2->AsObjectClosureNoAddRef();
        tTJSVariant *name = TJS_GET_VM_REG_ADDR(DataArea, code[3]);
"""
if t.count(anchor) != 1:
    raise SystemExit("decl anchor count=%d" % t.count(anchor))

L = []
L.append(anchor.rstrip("\n"))
L.append("        // [DSH-NULL-READ] reading a member through a null object -> 'Accessing to nullptr object'")
# [Muse 2026-12-11] 原文：L.append("        if(clo.Object == nullptr) {") / 原因：探针默认关闭，LILAS_PROBE_NULLREAD=1 才写盘（与 #68 共用变量），减噪。
L.append("        if(clo.Object == nullptr && std::getenv(\"LILAS_PROBE_NULLREAD\")) {")
L.append("            const char *dshH = std::getenv(\"HOME\");")
L.append("            std::string dshD = std::string(dshH ? dshH : \".\") + \"/Documents/dumped\";")
L.append("            std::filesystem::create_directories(dshD);")
L.append("            if(FILE *dshF = std::fopen((dshD + \"/nullread.txt\").c_str(), \"a\")) {")
L.append("                tTJSVariantClosure dshP = ra[-2].AsObjectClosureNoAddRef();")
L.append("                tTJSVariantClosure dshT = ra[-1].AsObjectClosureNoAddRef();")
L.append("                std::fprintf(dshF, \"null-object read member=%s objthis=%p flags=%u code1=%d code2=%d code3=%d tgt_ty=%d ra_m2ty=%d ra_m1ty=%d\\n\",")
L.append("                    ttstr(name->GetString()).AsStdString().c_str(),")
L.append("                    static_cast<void *>(clo.ObjThis), static_cast<unsigned>(flags),")
L.append("                    code[1], code[2], code[3], (int)ra_code2->Type(), (int)ra[-2].Type(), (int)ra[-1].Type());")
L.append("                std::fclose(dshF);")
L.append("            }")
L.append("        }")
body = "\n".join(L) + "\n"

t = t.replace(anchor, body, 1)
for inc in ("#include <cstdio>", "#include <cstdlib>", "#include <filesystem>", "#include <string>"):
    if inc not in t:
        ls = t.split("\n")
        for i, l in enumerate(ls):
            if l.lstrip().startswith("#include"):
                ls.insert(i, inc + " // [DSH-NULL-READ]")
                break
        t = "\n".join(ls)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched null-read probe: DSH-NULL-READ")
PY_DSH53
grep -q 'DSH-NULL-READ' "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" || { echo "::error::[DSH-PATCH-53] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-53 (null-read probe)"

# [DSH-PATCH-54 20261209] ring-buffer call trace for KAGWindow* entries
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" << 'PY_DSH54'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-CALL-RING" in t:
    # [Muse 2026-12-11] 原文：print("call ring already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if '/callring.txt' not in t:
        raise SystemExit("DSH-CALL-RING present but functional anchor /callring.txt missing (stale/partial patch?)")
    print("call ring already present (anchor verified)")
    raise SystemExit(0)
anchor = """    void tTJSInterCodeContext::ExecuteAsFunction(iTJSDispatch2 *objthis,
                                                 tTJSVariant **args,
                                                 tjs_int numargs,
                                                 tTJSVariant *result,
                                                 tjs_int start_ip) {
"""
if t.count(anchor) != 1:
    raise SystemExit("ExecuteAsFunction anchor count=%d" % t.count(anchor))

L = []
L.append(anchor.rstrip("\n"))
L.append("        { // [DSH-CALL-RING] read-only: ring buffer of callee names, dumped on KAGWindow* entries")
L.append("            static const char *dshRing[8] = {nullptr};")
L.append("            static int dshRingIdx = 0;")
L.append("            const tjs_char *dshNm = (Block ? Block->GetName() : nullptr);")
L.append("            std::string dshName = dshNm ? ttstr(dshNm).AsStdString() : std::string();")
L.append("            if(dshName.find(\"KAGWindow\") != std::string::npos) {")
L.append("                const char *dshH = std::getenv(\"HOME\");")
L.append("                std::string dshD = std::string(dshH ? dshH : \".\") + \"/Documents/dumped\";")
L.append("                std::filesystem::create_directories(dshD);")
L.append("                if(FILE *dshF = std::fopen((dshD + \"/callring.txt\").c_str(), \"a\")) {")
L.append("                    std::fprintf(dshF, \"ENTER %s objthis=%p\\n\", dshName.c_str(), static_cast<void *>(objthis));")
L.append("                    for(int dshI = 1; dshI <= 8; ++dshI) {")
L.append("                        const char *dshPrev = dshRing[(dshRingIdx - dshI + 16) % 8];")
L.append("                        if(dshPrev) std::fprintf(dshF, \"  prev%d %s\\n\", dshI, dshPrev);")
L.append("                    }")
L.append("                    std::fclose(dshF);")
L.append("                }")
L.append("            }")
L.append("            dshRing[dshRingIdx] = dshName.empty() ? \"(unnamed)\" : dshName.c_str();")
L.append("            dshRingIdx = (dshRingIdx + 1) % 8;")
L.append("        }")
body = "\n".join(L) + "\n"

t = t.replace(anchor, body, 1)
for inc in ("#include <cstdio>", "#include <cstdlib>", "#include <filesystem>", "#include <string>"):
    if inc not in t:
        ls = t.split("\n")
        for i, l in enumerate(ls):
            if l.lstrip().startswith("#include"):
                ls.insert(i, inc + " // [DSH-CALL-RING]")
                break
        t = "\n".join(ls)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched call ring: DSH-CALL-RING")
PY_DSH54
grep -q 'DSH-CALL-RING' "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" || { echo "::error::[DSH-PATCH-54] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-54 (call ring)"

# [DSH-PATCH-56 20261210] correlate class instantiation vs null objthis entries (+ caller hint)
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" << 'PY_DSH56'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-NEW-TRACE" in t:
    # [Muse 2026-12-11] 原文：print("new trace already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if '/newtrace.txt' not in t:
        raise SystemExit("DSH-NEW-TRACE present but functional anchor /newtrace.txt missing (stale/partial patch?)")
    print("new trace already present (anchor verified)")
    raise SystemExit(0)

anchor_new = """            iTJSDispatch2 *dsp = new inherited();"""
if t.count(anchor_new) != 1:
    raise SystemExit("CreateNew anchor count=%d" % t.count(anchor_new))
# [Muse 2026-12-11] 原文：两处探针块以裸 { 开头（无条件写盘） / 原因：探针默认关闭，LILAS_PROBE_NEW=1 才写盘，减噪；以下两处 { 改为 if(std::getenv("LILAS_PROBE_NEW")) {。
new_a = """            iTJSDispatch2 *dsp = new inherited();
            if(std::getenv("LILAS_PROBE_NEW")) { // [DSH-NEW-TRACE] class instantiation
                const char *dshH = std::getenv("HOME");
                std::string dshD = std::string(dshH ? dshH : ".") + "/Documents/dumped";
                std::filesystem::create_directories(dshD);
                if(FILE *dshF = std::fopen((dshD + "/newtrace.txt").c_str(), "a")) {
                    std::fprintf(dshF, "NEW class=%s dsp=%p\\n",
                        ttstr(Name ? Name : TJS_W("?")).AsStdString().c_str(),
                        static_cast<void *>(dsp));
                    std::fclose(dshF);
                }
            }"""
t = t.replace(anchor_new, new_a, 1)

anchor_exec = """        TJSVariantArrayStackAddRef();"""
if t.count(anchor_exec) != 1:
    raise SystemExit("ExecuteAsFunction anchor count=%d" % t.count(anchor_exec))
new_b = """        TJSVariantArrayStackAddRef();
        if(std::getenv("LILAS_PROBE_NEW")) { // [DSH-NEW-TRACE] entry bookkeeping + null objthis report (read-only)
            static void *dshPrevCtx = nullptr;
            static std::string dshPrevName;
            const tjs_char *dshNm = (Block ? Block->GetName() : nullptr);
            std::string dshName = dshNm ? ttstr(dshNm).AsStdString() : std::string();
            if(!objthis) {
                const char *dshH = std::getenv("HOME");
                std::string dshD = std::string(dshH ? dshH : ".") + "/Documents/dumped";
                std::filesystem::create_directories(dshD);
                if(FILE *dshF = std::fopen((dshD + "/newtrace.txt").c_str(), "a")) {
                    std::fprintf(dshF, "ENTRY-NULL this=%p ctx=%d block=%s caller=%s\\n",
                        static_cast<void *>(this), static_cast<int>(ContextType),
                        dshName.c_str(), dshPrevName.c_str());
                    std::fclose(dshF);
                }
            }
            dshPrevCtx = static_cast<void *>(this);
            dshPrevName = dshName;
            (void)dshPrevCtx;
        }"""
t = t.replace(anchor_exec, new_b, 1)

for inc in ("#include <cstdio>", "#include <cstdlib>", "#include <filesystem>", "#include <string>"):
    if inc not in t:
        ls = t.split("\n")
        for i, l in enumerate(ls):
            if l.lstrip().startswith("#include"):
                ls.insert(i, inc + " // [DSH-NEW-TRACE]")
                break
        t = "\n".join(ls)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched new trace (with caller hint): DSH-NEW-TRACE")
PY_DSH56
grep -q 'DSH-NEW-TRACE' "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" || { echo "::error::[DSH-PATCH-56] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-56 (new trace)"

# [DSH-PATCH-57 20261210] FIX: objthis-proxy must not be a stack local
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" << 'PY_DSH57'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-PROXY-HEAP" in t:
    # [Muse 2026-12-11] 原文：print("proxy fix already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if 'new tTJSObjectProxy()' not in t:
        raise SystemExit("DSH-PROXY-HEAP present but functional anchor new tTJSObjectProxy() missing (stale/partial patch?)")
    print("proxy fix already present (anchor verified)")
    raise SystemExit(0)
old = """            tTJSObjectProxy proxy;
            if(objthis) {
                proxy.SetObjects(objthis, Block->GetTJS()->GetGlobalNoAddRef());
                // TODO: caching of objthis-proxy

                ra[-2] = &proxy;
            } else {
                proxy.SetObjects(nullptr, nullptr);

                iTJSDispatch2 *global = Block->GetTJS()->GetGlobalNoAddRef();

                ra[-2].SetObject(global, global);
            }
"""
if t.count(old) != 1:
    raise SystemExit("proxy block anchor count=%d" % t.count(old))
new = """            // [DSH-PROXY-HEAP] the proxy used to live on the stack while ra[-2] kept its address;
            // any class body that outlived the frame then read a dangling pointer and crashed with
            // "Accessing to nullptr object". Heap-allocate it with refcount, as upstream TJS2 does.
            if(objthis) {
                tTJSObjectProxy *proxy = new tTJSObjectProxy();
                proxy->SetObjects(objthis, Block->GetTJS()->GetGlobalNoAddRef());
                ra[-2] = proxy;
                proxy->Release();
            } else {
                iTJSDispatch2 *global = Block->GetTJS()->GetGlobalNoAddRef();
                ra[-2].SetObject(global, global);
            }
"""
t = t.replace(old, new, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched proxy lifetime: DSH-PROXY-HEAP")
PY_DSH57
grep -q 'DSH-PROXY-HEAP' "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" || { echo "::error::[DSH-PATCH-57] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-57 (proxy lifetime)"

# [DSH-PATCH-58 20261210] null `%-2` (objthis-proxy) falls back to the global object on read (v2)
# [Muse 2026-12-11] 保留：menuread 两会话各 696 行、ip 分布相同，无法证明 %-2 回退已死；删掉可能让目前成功的 %-2 MenuItem 读回归 null。待 A/B 验证后再定去留。
# [Muse 2026-12-13] 更正：原注释称「仅类型为 null 时回退」有误——#58 条件 Type()==1 是 tvtObject，对任何 %-2 真对象都回退 global，与 #69 修复前同款过宽；已由 #77 收窄为 tvtVoid 或 clo.Object==nullptr，待 VM 验证。
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" << 'PY_DSH58'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-PROXY-FALLBACK" in t:
    # [Muse 2026-12-11] 原文：print("proxy fallback already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if 'if(code[2] == -2' not in t:
        raise SystemExit("DSH-PROXY-FALLBACK present but functional anchor if(code[2] == -2 missing (stale/partial patch?)")
    print("proxy fallback already present (anchor verified)")
    raise SystemExit(0)
anchor = """        tTJSVariantClosure clo = ra_code2->AsObjectClosureNoAddRef();
        tTJSVariant *name = TJS_GET_VM_REG_ADDR(DataArea, code[3]);
"""
if t.count(anchor) != 1:
    raise SystemExit("anchor count=%d" % t.count(anchor))

L = []
L.append(anchor.rstrip("\n"))
L.append("        // [DSH-PROXY-FALLBACK] `%-2` cleared to Null still keeps a stale object pointer, so")
L.append("        // testing clo.Object alone is not enough - test the variant type.")
L.append("        if(code[2] == -2 && (static_cast<int>(ra_code2->Type()) == 1 || clo.Object == nullptr)) {")
L.append("            iTJSDispatch2 *dshGFb = Block->GetTJS()->GetGlobalNoAddRef();")
L.append("            if(dshGFb) {")
L.append("                clo.Object = dshGFb;")
L.append("                if(!clo.ObjThis) clo.ObjThis = dshGFb;")
L.append("            }")
L.append("        }")
body = "\n".join(L) + "\n"

t = t.replace(anchor, body, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched proxy fallback v2: DSH-PROXY-FALLBACK")
PY_DSH58
grep -q 'DSH-PROXY-FALLBACK' "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" || { echo "::error::[DSH-PATCH-58] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-58 (proxy fallback)"

# [DSH-PATCH-77 20261213] [Muse 2026-12-13] null-gate for #58 (same flaw as pre-#72 #69)
# #58's condition `code[2] == -2 && (Type() == 1 || clo.Object == nullptr)` fires on
# ANY %-2 read holding a real object: Type() 1 is tvtObject, not null (enum:
# tvtVoid=0, tvtObject=1, tvtString=2, tvtOctet=3, tvtInteger=4, tvtReal=5).
# It therefore replaces the real objthis proxy in %-2 with global on every read,
# the same over-broad redirect #72 fixed for #69 (which broke Initiallze.tjs:741
# %-4.count). Instance-member reads through %-2 only survived because the proxy's
# own PropGet falls back to global on MEMBERNOTFOUND anyway.
# Fix (one condition, nothing else): redirect only when %-2 really holds nothing --
# cleared variant (tvtVoid) or no object pointer. A real proxy/object keeps its
# own members; global-name reads still resolve via the proxy fallback.
# Rollback: delete this block and rebuild (clean checkout restores #58 exactly).
# Verification (VM, pending): rebuild krkr2, LOOP5 6/6 + A1 open OK + menuread
# ip distribution unchanged; device retest by Yi before claiming fixed.
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" << 'PY_DSH77'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-PATCH-77" in t:
    if "static_cast<int>(ra_code2->Type()) == 0 || clo.Object == nullptr" not in t:
        raise SystemExit("DSH-PATCH-77 present but null-gate condition missing (stale/partial patch?)")
    print("proxy fallback null-gate already present (anchor verified)")
    raise SystemExit(0)
anchor = "        if(code[2] == -2 && (static_cast<int>(ra_code2->Type()) == 1 || clo.Object == nullptr)) {"
if t.count(anchor) != 1:
    raise SystemExit("anchor count=%d" % t.count(anchor))
new = "\n".join([
    "        // [DSH-PATCH-77] null-gate for #58: Type()==1 is tvtObject (a real object),",
    "        // not null; only a cleared %-2 (tvtVoid) or a null object may fall back to",
    "        // global. A real objthis proxy keeps its own members (proxy PropGet already",
    "        // falls back to global on MEMBERNOTFOUND).",
    "        if(code[2] == -2 && (static_cast<int>(ra_code2->Type()) == 0 || clo.Object == nullptr)) {",
])
t = t.replace(anchor, new, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched proxy fallback null-gate: DSH-PATCH-77")
PY_DSH77
grep -q 'DSH-PATCH-77' "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" || { echo "::error::[DSH-PATCH-77] not applied" >&2; exit 1; }
grep -q 'static_cast<int>(ra_code2->Type()) == 0 || clo.Object == nullptr' "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" || { echo "::error::[DSH-PATCH-77] null-gate condition missing" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-77 (proxy fallback null-gate)"

# [DSH-PATCH-59 20261210] log the exact IP of a null-object property read
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" << 'PY_DSH59'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-GPD-IP" in t:
    # [Muse 2026-12-11] 原文：print("gpd ip probe already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if '/gpdnil.txt' not in t:
        raise SystemExit("DSH-GPD-IP present but functional anchor /gpdnil.txt missing (stale/partial patch?)")
    print("gpd ip probe already present (anchor verified)")
    raise SystemExit(0)
anchor = """                    case VM_GPD:
                        GetPropertyDirect(ra, code, 0);"""
if t.count(anchor) != 1:
    raise SystemExit("VM_GPD anchor count=%d" % t.count(anchor))

L = []
L.append(anchor.rstrip("\n"))
L.append("                        { // [DSH-GPD-IP] exact instruction of a null-object read")
L.append("                            const char *dshGate59 = std::getenv(\"LILAS_PROBE_GPD\");")
L.append("                            if(dshGate59 && static_cast<int>(TJS_GET_VM_REG_ADDR(ra, code[2])->Type()) == 1) {")
L.append("                                const char *dshH = std::getenv(\"HOME\");")
L.append("                                std::string dshD = std::string(dshH ? dshH : \".\") + \"/Documents/dumped\";")
L.append("                                std::filesystem::create_directories(dshD);")
L.append("                                if(FILE *dshF = std::fopen((dshD + \"/gpdnil.txt\").c_str(), \"a\")) {")
L.append("                                    std::fprintf(dshF, \"GPD ip=%ld code1=%d code2=%d code3=%d name=%s context=%p\\n\",")
L.append("                                        static_cast<long>(code - CodeArea), code[1], code[2], code[3],")
L.append("                                        ttstr(TJS_GET_VM_REG(DataArea, code[3]).GetString()).AsStdString().c_str(),")
L.append("                                        static_cast<const void *>(this));")
L.append("                                    std::fclose(dshF);")
L.append("                                }")
L.append("                            }")
L.append("                        }")
body = "\n".join(L) + "\n"

t = t.replace(anchor, body, 1)
for inc in ("#include <cstdio>", "#include <cstdlib>", "#include <filesystem>", "#include <string>"):
    if inc not in t:
        ls = t.split("\n")
        for i, l in enumerate(ls):
            if l.lstrip().startswith("#include"):
                ls.insert(i, inc + " // [DSH-GPD-IP]")
                break
        t = "\n".join(ls)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched gpd ip probe: DSH-GPD-IP")
PY_DSH59
grep -q 'DSH-GPD-IP' "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" || { echo "::error::[DSH-PATCH-59] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-59 (gpd ip probe)"

# [DSH-PATCH-71 20261211] [Muse 2026-12-11] 临时诊断：记录崩溃点 ra[code[2]] 的类型与对象指针（两会话对照用）
# 门控：LILAS_PROBE_RA=1，默认关闭；只在命中 ip=741 的 .count 读、或 MenuItem 空寄存器读时写一行到 dumped/radump.txt，
# 不改控制流、不改时序（除命中行外零写盘）。ip=741 来自当前证据（HEAD 构建 readfail member=count ip=741）；
# 若代码偏移导致 ip 变化，需同步更新此处字面量。会话区分：行内带 pid 与 VM 上下文指针 ctx（局限见报告）。
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" << 'PY_DSH71'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-RA-DUMP" in t:
    # [Muse 2026-12-11] 原文：print("ra dump already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if '"/radump.txt"' not in t:
        raise SystemExit("DSH-RA-DUMP present but functional anchor /radump.txt missing (stale/partial patch?)")
    print("ra dump already present (anchor verified)")
    raise SystemExit(0)
anchor = """                    case VM_GPD:
                        GetPropertyDirect(ra, code, 0);"""
if t.count(anchor) != 1:
    raise SystemExit("VM_GPD anchor count=%d" % t.count(anchor))

L = []
L.append("                    case VM_GPD:")
L.append("                        { // [DSH-RA-DUMP] [Muse 2026-12-11] 崩溃点寄存器快照：只命中才写一行")
L.append("                            const char *dshGate71 = std::getenv(\"LILAS_PROBE_RA\");")
L.append("                            if(dshGate71) {")
L.append("                                long dshIp71 = static_cast<long>(code - CodeArea);")
L.append("                                std::string dshNm71 = ttstr(TJS_GET_VM_REG(DataArea, code[3]).GetString()).AsStdString();")
L.append("                                tTJSVariant *dshRa71 = TJS_GET_VM_REG_ADDR(ra, code[2]);")
L.append("                                int dshTy71 = static_cast<int>(dshRa71->Type());")
L.append("                                if((dshIp71 == 741 && dshNm71 == \"count\") || (dshNm71 == \"MenuItem\" && dshTy71 == 1)) {")
L.append("                                    const char *dshH = std::getenv(\"HOME\");")
L.append("                                    std::string dshD = std::string(dshH ? dshH : \".\") + \"/Documents/dumped\";")
L.append("                                    std::filesystem::create_directories(dshD);")
L.append("                                    static int dshHit71 = 0;")
L.append("                                    ++dshHit71;")
L.append("                                    if(FILE *dshF = std::fopen((dshD + \"/radump.txt\").c_str(), \"a\")) {")
L.append("                                        std::fprintf(dshF, \"pid=%d ctx=%p hit=%d ip=%ld member=%s code2=%d ty=%d obj=%p\\n\",")
L.append("                                            static_cast<int>(::getpid()), static_cast<const void *>(this), dshHit71, dshIp71,")
L.append("                                            dshNm71.c_str(), code[2], dshTy71,")
L.append("                                            static_cast<void *>(dshRa71->AsObjectNoAddRef()));")
L.append("                                        std::fclose(dshF);")
L.append("                                    }")
L.append("                                }")
L.append("                            }")
L.append("                        }")
L.append("                        GetPropertyDirect(ra, code, 0);")
body = "\n".join(L) + "\n"

t = t.replace(anchor, body, 1)
for inc in ("#include <cstdio>", "#include <cstdlib>", "#include <filesystem>", "#include <string>", "#include <unistd.h>"):
    if inc not in t:
        ls = t.split("\n")
        for i, l in enumerate(ls):
            if l.lstrip().startswith("#include"):
                ls.insert(i, inc + " // [DSH-RA-DUMP]")
                break
        t = "\n".join(ls)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched ra dump probe: DSH-RA-DUMP")
PY_DSH71
grep -q 'DSH-RA-DUMP' "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" || { echo "::error::[DSH-PATCH-71] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-71 (ra dump probe)"









# [DSH-PATCH-55 20261209] FIX: null objthis falls back to the global object (top-level `this`)
# [Muse 2026-12-11] 保留：删掉则无 objthis 的自由调用又会把 null 传进 ra[-1]，KAGWindow 链等处直接崩；语义代价：自由调用的 this 变 global——与 TJS 顶层 this 即 global 的语义一致，代价低。
python3 - "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" << 'PY_DSH55'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text(encoding="utf-8")
if "DSH-OBJTHIS-FIX" in t:
    # [Muse 2026-12-11] 原文：print("objthis fix already present"); raise SystemExit(0) /
    #   原因：标记残留时静默跳过会造成假 Verified；现校验功能锚点仍在，缺失则报错。
    if 'iTJSDispatch2 *dshThis = objthis;' not in t:
        raise SystemExit("DSH-OBJTHIS-FIX present but functional anchor iTJSDispatch2 *dshThis = objthis; missing (stale/partial patch?)")
    print("objthis fix already present (anchor verified)")
    raise SystemExit(0)
old = """                ra[-1].SetObject(objthis, objthis);
                ra[0].Clear();"""
new = """                // [DSH-OBJTHIS-FIX] a free call (no objthis) must see the global object as
                // `this`, otherwise `chgthis %x, %-1` propagates null and scripts crash with
                // "Accessing to nullptr object" (KAGWindow -> createMenus -> createMyMenus).
                {
                    iTJSDispatch2 *dshThis = objthis;
                    if(!dshThis) dshThis = Block->GetTJS()->GetGlobalNoAddRef();
                    ra[-1].SetObject(dshThis, dshThis);
                }
                ra[0].Clear();"""
if t.count(old) != 1:
    raise SystemExit("ra[-1] anchor count=%d" % t.count(old))
t = t.replace(old, new, 1)
p.write_text(t, encoding="utf-8")
print("[krkr2] Patched objthis fallback: DSH-OBJTHIS-FIX")
PY_DSH55
grep -q 'DSH-OBJTHIS-FIX' "${SRC_DIR}/cpp/core/tjs2/tjsInterCodeExec.cpp" || { echo "::error::[DSH-PATCH-55] not applied" >&2; exit 1; }
echo "[krkr2] Verified DSH-PATCH-55 (objthis fallback)"








# [DSH-PATCH-48] ROLLED BACK 2026-12-09: retrying the write after DeleteMember made the
# script re-run 305 times (no open() ever returned). Property-level retry is NOT the fix;
# the member gets re-created as a closure by the script's own re-execution.













: the dump call could not be placed reliably in
# tick() with this fork's sources; reverted to keep the krkr2 engine build green.
# Storage visibility itself is proven (see D36).


# [DSH-PATCH-39] ROLLED BACK 2026-12-09: the storage-dump hook did not compile against
# this fork's tTJSBinaryStream API; removed to keep the engine build green.
# (Root-cause work on the krkr2 second-session problem needs the game's script text;
#  see docs/DSH-CHANGELOG.md D27/D35.)



# [DSH-PATCH-37] ROLLED BACK 2026-12-09: swallowing the access-denied made the KAG
# script retry the write forever; kept here as a marker only.









# [Muse 2026-12-11] 原文（已删）：echo "[krkr2] Verified DSH-PATCH-26 (GC before VM teardown)" 与
#   echo "[krkr2] Verified DSH-PATCH-24 source cap: 192MB (iOS branch)" /
#   原因：两行是无检查的重复 Verified 回显；真正的 grep 校验已在补丁应用处（#26 约 L3210、#24 源码级断言约 L3179），留在这里会造成未校验也显示已验证的假象。

echo "[krkr2] Patching vcpkg cocos2dx port so Director::~Director() does not call exit(0) on embedded iOS..."
python3 - "${SRC_DIR}/vcpkg/ports/cocos2dx" << 'PY'
import pathlib, sys

port_dir = pathlib.Path(sys.argv[1])
patch_file = port_dir / "patch" / "fix-ios-embedded-no-exit.patch"
patch_content = """diff --git a/cocos/base/CCDirector.cpp b/cocos/base/CCDirector.cpp
--- a/cocos/base/CCDirector.cpp
+++ b/cocos/base/CCDirector.cpp
@@ -197,9 +197,6 @@ Director::~Director()
     ScriptEngineManager::destroyInstance();
 #endif
 
-#if (CC_TARGET_PLATFORM == CC_PLATFORM_IOS)
-    exit(0);
-#endif
 }
 
 void Director::setDefaultValues(void)
"""
patch_file.write_text(patch_content, encoding="utf-8")

portfile = port_dir / "portfile.cmake"
txt = portfile.read_text(encoding="utf-8")
marker = "        patch/remove-oppo-game-tuning.patch"
replacement = marker + "\n        patch/fix-ios-embedded-no-exit.patch"
if "fix-ios-embedded-no-exit.patch" not in txt:
    if txt.count(marker) != 1:
        raise SystemExit(f"Expected 1 match for remove-oppo-game-tuning.patch in portfile.cmake, found {txt.count(marker)}")
    portfile.write_text(txt.replace(marker, replacement, 1), encoding="utf-8")
print("[krkr2] Patched vcpkg/ports/cocos2dx OK (embedded iOS Director::~Director() no longer calls exit(0)).")
PY

if command -v ccache >/dev/null 2>&1; then
  echo "[krkr2] Enabling ccache compiler launchers in shinki/build.rs..."
  python3 - "${SRC_DIR}/shinki/build.rs" << 'PY'
import pathlib, sys

p = pathlib.Path(sys.argv[1])
txt = p.read_text(encoding="utf-8")
anchor = '        ("KRKR2_SHINKI_EMU".into(), "ON".into()),'
addition = anchor + """
        ("CMAKE_C_COMPILER_LAUNCHER".into(), "ccache".into()),
        ("CMAKE_CXX_COMPILER_LAUNCHER".into(), "ccache".into()),
        ("CMAKE_OBJC_COMPILER_LAUNCHER".into(), "ccache".into()),
        ("CMAKE_OBJCXX_COMPILER_LAUNCHER".into(), "ccache".into()),"""
if "CMAKE_CXX_COMPILER_LAUNCHER" not in txt:
    if txt.count(anchor) != 1:
        raise SystemExit(f"Expected 1 match for KRKR2_SHINKI_EMU in shinki/build.rs, found {txt.count(anchor)}")
    p.write_text(txt.replace(anchor, addition, 1), encoding="utf-8")
print("[krkr2] Enabled ccache in shinki/build.rs OK.")
PY
fi

# [DSH-PATCH-host-toolchain] Host toolchain dir prepared on the macOS build VM
# (bison 3.8.2, cmake, autotools, ccache...). shinki/build.rs hard-requires
# Bison >= 3.8.2 because cpp/core/tjs2/bison/*.y start with `%require "3.8.2"`,
# while Xcode/CLT only ship /usr/bin/bison 2.3, which aborts the build with:
#   KrKr2 native core build failed: /usr/bin/bison reports
#   "bison (GNU Bison) 2.3"; the grammar requires Bison >= 3.8.2
# Prepending the prepared dir to PATH (and pinning BISON_EXECUTABLE) makes
# verify_bison() and tjs2's find_program(BISON_EXECUTABLE ...) resolve to 3.8.2.
if [[ -x /Users/asahi/tools/bin/bison ]]; then
  export PATH="/Users/asahi/tools/bin:${PATH}"
  export BISON_EXECUTABLE="/Users/asahi/tools/bin/bison"
  echo "[krkr2] Using prepared host toolchain /Users/asahi/tools/bin (bison: $(bison --version | head -1)) OK."
fi

# [DSH-PATCH-rustup-offline] Offline-safe rustup shim.
# .shinki/core-ci.py unconditionally runs
#     rustup toolchain install 1.99.1 --profile minimal --no-self-update
#     rustup target add --toolchain 1.99.1 <target>
#     rustup component add --toolchain 1.99.1 llvm-tools-preview
# and the first one always fetches https://static.rust-lang.org/dist/channel-rust-1.99.1.toml.sha256
# even when the toolchain is already unpacked. On an offline/blocked network that
# aborts the build with "error downloading file ... Operation timed out".
# The shim short-circuits those three calls when the toolchain/target/component is
# already present on disk and forwards everything else to the real rustup.
_REAL_RUSTUP="$(command -v rustup || true)"
if [[ -n "${_REAL_RUSTUP}" && -x "${_REAL_RUSTUP}" ]]; then
  RUSTUP_SHIM_DIR="${WORK_DIR}/bin"
  mkdir -p "${RUSTUP_SHIM_DIR}"
  cat > "${RUSTUP_SHIM_DIR}/rustup" <<SHIM
#!/bin/bash
REAL_RUSTUP="${_REAL_RUSTUP}"
rustup_home="\${RUSTUP_HOME:-\${HOME}/.rustup}"
skip_ok() { echo "info: [DSH-offline-shim] \$1"; exit 0; }
tc_name() {
  local n="" args=("\$@")
  for ((i=0;i<\${#args[@]};i++)); do
    if [[ "\${args[\$i]}" == "--toolchain" ]]; then n="\${args[\$((i+1))]}"; fi
  done
  if [[ -z "\$n" ]]; then n="\${RUSTUP_TOOLCHAIN:-}"; fi
  printf '%s' "\$n"
}
case "\${1:-}:\${2:-}" in
  toolchain:install)
    tc="\${3:-}"
    if [[ -n "\$tc" ]] && compgen -G "\${rustup_home}/toolchains/\${tc}-*" >/dev/null; then
      skip_ok "toolchain \${tc} already unpacked in \${rustup_home}/toolchains"
    fi
    ;;
  target:add)
    tc="\$(tc_name "\$@")"; tgt="\${3:-}"
    if [[ -n "\$tc" && -n "\$tgt" ]] && compgen -G "\${rustup_home}/toolchains/\${tc}-*/lib/rustlib/\${tgt}" >/dev/null; then
      skip_ok "target \${tgt} already installed for \${tc}"
    fi
    ;;
  component:add)
    tc="\$(tc_name "\$@")"; comp="\${3:-}"
    if [[ -n "\$tc" && -n "\$comp" ]] && compgen -G "\${rustup_home}/toolchains/\${tc}-*/lib/rustlib/manifest-\${comp}-*.toml" >/dev/null; then
      skip_ok "component \${comp} already installed for \${tc}"
    fi
    ;;
esac
exec "\${REAL_RUSTUP}" "\$@"
SHIM
  chmod 0755 "${RUSTUP_SHIM_DIR}/rustup"
  echo "[krkr2] Installed offline-safe rustup shim at ${RUSTUP_SHIM_DIR}/rustup (real: ${_REAL_RUSTUP}) OK."
fi

echo "[krkr2] Running upstream verified iOS build (.shinki/core-ci.py --target ${KRKR2_TARGET})..."
rm -rf "${REPORT_DIR}"
mkdir -p "${REPORT_DIR}"

(
  cd "${SRC_DIR}"
  if [[ -x "${WORK_DIR}/bin/rustup" ]]; then
    export PATH="${WORK_DIR}/bin:${PATH}"
  fi
  python3 -B .shinki/core-ci.py \
    --target "${KRKR2_TARGET}" \
    --mode signed-input \
    --out "${REPORT_DIR}"
)

DYLIB_PATH="$(python3 -c '
import json, pathlib, sys
jsonl = pathlib.Path(sys.argv[1]) / "cargo.jsonl"
dylibs = []
for line in jsonl.read_text(encoding="utf-8").splitlines():
    msg = json.loads(line)
    if msg.get("reason") == "compiler-artifact" and "cdylib" in msg.get("target", {}).get("crate_types", []):
        dylibs.extend(p for p in msg.get("filenames", []) if p.endswith(".dylib"))
if len(dylibs) != 1:
    raise SystemExit(f"Expected 1 cdylib, got: {dylibs}")
print(dylibs[0])
' "${REPORT_DIR}")"

echo "[krkr2] Built dylib: ${DYLIB_PATH}"
xcrun otool -D "${DYLIB_PATH}"

FW_DIR="${VENDOR_FW_DIR}/krkr2.framework"
rm -rf "${FW_DIR}"
mkdir -p "${FW_DIR}/cores/krkr2/Resources"

cp "${DYLIB_PATH}" "${FW_DIR}/krkr2"
chmod 0755 "${FW_DIR}/krkr2"

# [Muse 2026-12-11] 与 shinki 脚本同款（scripts/build_shinki_rust_engine_ios.sh 约 L308）：
# 确保 Mach-O LC_ID_DYLIB 为 @rpath/krkr2.framework/krkr2，否则 iOS 签名/dlopen 会失败。
xcrun install_name_tool -id "@rpath/krkr2.framework/krkr2" "${FW_DIR}/krkr2"

# NativeOwner.cpp (SHINKI_EMU_STATIC_CORE && __APPLE__) resolves:
#   module_path.parent_path() / "cores/krkr2/Resources"
if [[ ! -d "${SRC_DIR}/ui/cocos-studio" ]]; then
  echo "Expected ui/cocos-studio resources missing in ${SRC_DIR}" >&2
  exit 1
fi
cp -R "${SRC_DIR}/ui/cocos-studio/." "${FW_DIR}/cores/krkr2/Resources/"

# Preserve upstream license notices inside the framework bundle
cp "${SRC_DIR}/LICENSE" "${FW_DIR}/LICENSE-KRKR2"
if [[ -f "${SRC_DIR}/MODIFICATIONS.md" ]]; then
  cp "${SRC_DIR}/MODIFICATIONS.md" "${FW_DIR}/MODIFICATIONS.md"
fi

# [Muse 2026-12-11] M6 版本核对：本模板的 MinimumOSVersion 原文是 16.0，App 的部署目标是 iOS 17.0
# （ios/project.yml 全局与 target 两处 deploymentTarget 均为 "17.0"），framework 随 App 打包、
# App 本身装不到 iOS 16 上，所以 16.0 的下限实际永远够不着，统一改成 17.0；CFBundleShortVersionString
# 的 1.5.0 是 krkr2 framework 自身的版本，有意不与 App 版本（0.2.2）同步——App 版本唯一来源是
# ios/project.yml 的 MARKETING_VERSION / CURRENT_PROJECT_VERSION，经 $(...) 进 Info.plist。
cat > "${FW_DIR}/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>krkr2</string>
    <key>CFBundleIdentifier</key>
    <string>com.lilasgal.engine.krkr2</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>krkr2</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleShortVersionString</key>
    <string>1.5.0</string>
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

echo "[krkr2] Verifying packaged framework..."
# [Muse 2026-12-11] 原文：xcrun otool -D "${FW_DIR}/krkr2" / 原因：只打印不校验，LC_ID 错误会漏网；改为捕获输出并 grep 断言（与 shinki 脚本约 L349-351 同款）。
OTOOL_OUT="$(xcrun otool -D "${FW_DIR}/krkr2")"
echo "${OTOOL_OUT}"
grep -Fq "@rpath/krkr2.framework/krkr2" <<< "${OTOOL_OUT}"
NM_OUT="$(xcrun nm -gUj "${FW_DIR}/krkr2")"
grep -Fqx "_shinki_emu_query" <<< "${NM_OUT}"
test -d "${FW_DIR}/cores/krkr2/Resources"
plutil -lint "${FW_DIR}/Info.plist"

echo "[krkr2] Verifying built-in NCB plugins survived iOS linking (UTF-8 / UTF-16LE)..."
python3 - "${FW_DIR}/krkr2" << 'PY'
import pathlib, sys

raw = pathlib.Path(sys.argv[1]).read_bytes()
required = [
    "motionplayer.dll",
    "emoteplayer.dll",
    "layerExDraw.dll",
    "KAGParserEx.dll",
    "ScriptsEx.dll",
    "TextRender.dll",
    "getSample.dll",
    "psbfile.dll",
    "fstat.dll",
    "PackinOne.dll",
    "layerExBTOA.dll",
    "layerExRaster.dll",
    "layerExAreaAverage.dll",
    "util_generic.dll",
    "lzfs.dll",
    "json.dll",
    "taglist",
    "SHINKI_EMU_KRKR_DBG Dict::loadStruct FAIL",
    "not support psb file format version > 4",
    "Invalid or truncated PSB array (n=",
    "SHINKI_EMU_KRKR_DBG PrimaryMouseDown",
    "SHINKI_EMU_KRKR_DBG D3DAdaptor::render",
]
missing = []
for name in required:
    found_u8 = name.encode("utf-8") in raw
    found_u16 = name.encode("utf-16le") in raw
    if found_u8 or found_u16:
        print(f"  [OK] Plugin present in krkr2.framework: {name} (utf8={found_u8}, utf16le={found_u16})")
    else:
        print(f"::error::Built krkr2.framework is missing built-in plugin {name} (dead-stripped!)", file=sys.stderr)
        missing.append(name)
if missing:
    raise SystemExit(f"Missing built-in krkr2 plugins: {missing}")
PY

ARCHIVE_PATH="${OUT_ENGINES_DIR}/${ASSET_NAME}"
rm -f "${ARCHIVE_PATH}" "${ARCHIVE_PATH}.sha256"
tar -C "${VENDOR_FW_DIR}" -czf "${ARCHIVE_PATH}" krkr2.framework
shasum -a 256 "${ARCHIVE_PATH}" | tee "${ARCHIVE_PATH}.sha256"
ls -lh "${ARCHIVE_PATH}"
echo "[krkr2] SUCCESS: ${ARCHIVE_PATH}"

# [DSH-PATCH-60] REMOVED 2026-12-10: brace/py-quoting damage; timing tested host-side instead.
# [DSH-PATCH-61/63] REMOVED 2026-12-10: per-read file probes were far too noisy for a
# shipped engine (thousands of writes). One-shot startup diagnostics (#52) remain.
# [DSH-PATCH-62/64] REMOVED 2026-12-10: null-yield changed the error but did not fix it, and
# the startup retry re-ran the whole init (plugins reloaded) without succeeding. Strict semantics kept.