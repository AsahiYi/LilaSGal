<!-- [Muse 2026-12-11] 新建，依据：docs/ONS-PLAN.md 步骤 1-3（fork 骨架 + SDL 剥离设计 + shim）。
     状态：骨架，未编译出产物；manifest ons.enabled=false，不要把本目录当成已可用的引擎。 -->

# LilaONS — NScripter / ONScripter engine skeleton

> 状态（2026-12-11）：**骨架，未编译**。上游已选定并 pin，但
> `Project-Shinkirou/LilaONS` fork 尚未建立，`engines/manifest.json` 的
> `ons.commit` 仍为 `PENDING`，`enabled=false`。本目录是待移入 fork 的骨架，
> 不是已可用的引擎；宿主代码未做任何接线（也不应接，直到真编出产物）。

## 上游

- **YuriSizuku/OnscripterYuri** @ `c8d053c1af1e80900974ee184d645b1bdf03bc74`
  （2026-11-21，v0.7.7），GPL-2.0-or-later。选型理由见 `docs/ONS-PLAN.md §7`。
- 真实布局（2026-12-11 浅 clone 核实）：单一根 `CMakeLists.txt`（C++11，
  约 35 个 `src/onsyuri/*.cpp` + `renderer/gles_renderer.cpp`），入口
  `src/onsyuri/onscripter_main.cpp`（全局 `ONScripter ons;`，
  `openScript() → init() → executeLabel()` 阻塞主循环），依赖
  SDL2 / SDL2_ttf / SDL2_image / SDL2_mixer + Lua 5.4 + libjpeg-turbo +
  bzip2 + libogg（`vcpkg.json`）。无 iOS 构建目标；`#if defined(IOS)` 代码
  引用的 ObjC 辅助文件不在仓库中，上游 iOS 目前不可直接编译。
- `src/onsyuri_libretro/`（`SDL_libretro.c`）是 SDL 剥离的已有先例：
  用桩层实现 SDL 接口，画面/音频/输入走宿主回调。

## 目录

| 路径 | 内容 |
|---|---|
| `LICENSES/GPL-2.0.txt` | GPL-2.0 官方文本（gnu.org，17984 字节） |
| `NOTICE` | Ogapee / jh10001 / YuriSizuku 上游版权声明 |
| `MODIFICATIONS.md` | 对上游的全部改动记录（目前只有选型 + 骨架记录） |
| `shim/shinki_ons_shim.h` / `.cpp` | Shinki ABI v3 shim 骨架（query/describe/probe/open/input/control/state/frame/cancel/close/extension） |
| `shim/lilaons_host.h` | SDL 桩层 ↔ shim 的宿主回调接口定义 + 最小渲染路径设计 |
| `README.md` | 本文件 |

## Shim 设计要点（摘要，详见 `shim/lilaons_host.h` 注释）

- 宿主接线与其它五引擎同构：`dlopen → shinki_emu_query(3) → initialize →
  describe → open → input/control/state/frame → cancel → close`，
  能力只声明 `CAP_CPU_SURFACE`（RGBA8 CPU 帧），不声明文本钩子与渲染尺寸。
- `open()` 在引擎线程跑 ONScripter 阻塞主循环（`executeLabel()`）；
  `frame()` 从双缓冲取最新 RGBA 帧（`FRAME_READY` / `FRAME_UNCHANGED`），
  帧来自桩层对离屏 GLES FBO 的 `glReadPixels` 回读。
- 输入：`CoreApi.input` 的 key / pointer 事件进 shim 队列，由桩层的
  `SDL_PollEvent` 侧拉取；`CONTROL_PAUSE/RESUME` 置暂停标志
  （上游 `GlesRenderer` 已有 `pause()/resume()`）。
- 阶段 1（本骨架）：**无音频、无输入、无视频**——音频是空汇
  （`SDL_mixer` 调入桩层后丢弃），视频用上游已有的 `setVideoOff()` 关闭，
  待阶段 2 再接 AudioUnit 视频。`open()` 在未链接上游时返回 `CORE_ERROR`
  （`lilaons.not_linked`），不假装成功。
- 单实例：上游用全局 `ONScripter ons;`，同进程只允许一个会话；
  `reentrant=false`，二次 `open()` 在 `close()` 前返回 `INVALID_STATE`。
- GPL 合规：只出独立 `LilaONS.framework`，绝不静态链进主二进制；
  framework 内附 `LICENSES/GPL-2.0.txt` + `NOTICE` + `MODIFICATIONS.md`；
  App「关于」页的 GPL 声明位置见 `docs/ONS-PLAN.md §7`（步骤 7 未做）。

## 构建

`scripts/build_ons_ios.sh [aarch64-apple-ios|x86_64-apple-ios|aarch64-apple-ios-sim]`
——目前只做到 phase 2（读 manifest、取源码、拷 shim），phase 4
（CMake iOS 配置 + 编译）是 TODO，脚本会在该处明确退出码 2，不伪装成功。
iOS 构建需要 macOS + Xcode（Linux 上跑不了），见脚本内注释。
