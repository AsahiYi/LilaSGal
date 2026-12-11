// [Muse 2026-12-11] LilaONS 引擎入口：替代上游 onscripter_main.cpp 的 main()，
// 供 shinki_ons_shim.cpp 在 LILAONS_HAVE_ONS 时调用（见 shim 里
// lilaons_run_engine 的 extern 声明）。模式照上游 libretro 端口
// （src/onsyuri_libretro/libretro.cpp）：全局 ons + coding2utf16 在此定义，
// SDL 走 libretro 桩驱动（SDL_libretro.c + deps 子模块），不链接系统 SDL。
//
// 状态（如实）：本文件尚未在 macOS/iOS 上编译验证——VM 构建需先备齐
// deps 子模块（SDL/SDL_image/SDL_mixer/SDL_ttf/bzip2/lua），见
// scripts/build_ons_ios.sh phase 3 的依赖门槛。帧/输入与 shim 双缓冲、
// 输入队列的接线（lilaons_host.h）尚未完成：当前入口只负责把引擎
// 主循环跑起来，画面仍走 SDL_libretro 的 video 回调占位（丢弃），
// 因此即使编出 framework 也不能宣称能玩，manifest enabled 保持 false。
//
// GPL-2.0-or-later：本文件随 LilaONS.framework 独立分发，见 engines/ons/NOTICE。

#include <cstdio>
#include <cstring>
#include <string>
#include <unistd.h>

#include "ONScripter.h"
#include "gbk2utf16.h"
#include "sjis2utf16.h"

// 与上游 onscripter_main.cpp / libretro.cpp 相同的全局定义（上游代码以
// extern 方式引用）。onscripter_main.cpp 不参与本构建，避免 main() 冲突。
ONScripter ons;
Coding2UTF16 *coding2utf16 = NULL;
std::string g_stdoutpath = "stdout.txt";
std::string g_stderrpath = "stderr.txt";

extern "C" int lilaons_run_engine(const char *root_path, const char *save_dir,
                                  const char *encoding)
{
    if (root_path == NULL || root_path[0] == '\0') {
        fprintf(stderr, "[lilaons] empty root_path\n");
        return 1;
    }

    // 编码：shim 目前固定传 "gbk"（中文游戏友好，上游默认亦 GBK）。
    if (encoding != NULL && strcmp(encoding, "sjis") == 0) {
        coding2utf16 = new SJIS2UTF16();
    } else {
        coding2utf16 = new GBK2UTF16();
    }

    // 上游以工作目录为游戏根（libretro 端口同样 chdir 到游戏目录）。
    if (chdir(root_path) != 0) {
        fprintf(stderr, "[lilaons] chdir failed: %s\n", root_path);
        return 1;
    }
    ons.setArchivePath(root_path);
    if (save_dir != NULL && save_dir[0] != '\0') {
        ons.setSaveDir(save_dir);
    }
    // 阶段 1 无视频（docs/ONS-PLAN.md §7.4）：先跑通最小渲染路径。
    ons.setVideoOff();
    ons.setWindowMode();

    if (ons.openScript() != 0) {
        fprintf(stderr, "[lilaons] openScript failed\n");
        return 1;
    }
    if (ons.init() != 0) {
        fprintf(stderr, "[lilaons] init failed\n");
        return 1;
    }
    // 阻塞主循环，跑在 shim 的引擎线程上；close 路径的取消接线待
    // SDL 桩层完成后补（lilaons_host.h Q3）。
    ons.executeLabel();
    return 0;
}
