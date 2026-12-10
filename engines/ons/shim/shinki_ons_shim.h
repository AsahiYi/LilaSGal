// [Muse 2026-12-11] 新建，依据：docs/ONS-PLAN.md 步骤 3（写 shim：shinki_emu_query 返回能力、
// open(root) 启动、control 处理暂停/输入、帧回调出 RGBA），接口逐字对照
// ios/LilaSGal/Engine/shinki_emu_abi_v3.h（Shinki ABI v3，cbindgen 0.29.2 生成）。
// 状态：骨架。未定义 LILAONS_HAVE_ONS 时不链接任何上游符号，open() 明确返回
// CORE_ERROR（lilaons.not_linked），不假装能跑。定义 LILAONS_HAVE_ONS 后由
// fork 内打过补丁的 onscripter_main.cpp 提供 lilaons_run_engine()（见 .cpp）。
#ifndef LILAONS_SHINKI_ONS_SHIM_H
#define LILAONS_SHINKI_ONS_SHIM_H

#include "shinki_emu_abi_v3.h"

#ifdef __cplusplus
extern "C" {
#endif

// Shinki ABI v3 query entry. The host dlsyms this symbol (see
// ios/LilaSGal/Engine/ShinkiEngineSession.swift "Step 2/5 dlopen OK").
// Writes null on unsupported version, otherwise returns one immutable
// module table. Performs no IO, starts no workers, installs no logger.
__attribute__((visibility("default"))) ShinkiEmuStatus
shinki_emu_query(uint32_t version, const ShinkiEmuCoreApi **out_api);

#ifdef __cplusplus
} // extern "C"
#endif

#ifdef __cplusplus
// Plugin identity reported by CoreApi.describe. Kept in one place so the
// build script's nm check and the host's EngineRegistry agree.
#define LILAONS_FAMILY_ID "onscripter"
#define LILAONS_PLUGIN_ID "lilaons"
#define LILAONS_DISPLAY_NAME "LilaONS"
// Version carries the pinned upstream commit so a shipped framework can
// always be traced back to its exact upstream base (see NOTICE).
#define LILAONS_VERSION "0.1.0-shinki+onsyuri-c8d053c"
#define LILAONS_FAMILY_NAME "NScripter / ONScripter"
#endif

#endif // LILAONS_SHINKI_ONS_SHIM_H
