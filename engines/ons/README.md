<!-- [Muse 2026-12-11] 新建时为骨架说明；同日傍晚 ONS 接通可玩后更新状态（见 docs/ONS-PLAN.md §8）。 -->

# LilaONS — NScripter / ONScripter engine

> 状态（2026-12-11 傍晚）：**已接通可玩**。shim 作 libretro 前端
> （上游 libretro 端口 + SDL 桩驱动 + deps 静态链接），模拟器合成游戏与
> 真游戏冒烟通过（渲染/点击/文字/重进），0.2.5 (16) 已内置。
> `engines/manifest.json` ons `enabled=true`、`reentrant=true`；
> `Project-Shinkirou/LilaONS` fork 尚未建立，`ons.commit` 仍为 `PENDING`
> （源码 = pin 上游 + 构建脚本补丁，见 MODIFICATIONS.md）。
> 0.2.6 起音频已接 AudioQueue（44100Hz s16 立体声，模拟器以帧/非零采样统计验证）；真机是否有声待 Yi 确认，真机横屏待验证。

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
| `MODIFICATIONS.md` | 对上游的全部改动记录（选型 + 骨架 + 0.2.5 构建接通补丁） |
| `shim/shinki_ons_shim.h` / `.cpp` | Shinki ABI v3 shim 骨架（query/describe/probe/open/input/control/state/frame/cancel/close/extension） |
| `shim/lilaons_host.h` | SDL 桩层 ↔ shim 的宿主回调接口定义（早期设计，现行实现走 libretro 前端） |
| `shim/lilaons_engine_entry.cpp` | 引擎入口（替代上游 main） |
| `README.md` | 本文件 |

## Shim 设计要点（摘要，详见 `shim/lilaons_host.h` 注释）

- 宿主接线与其它五引擎同构：`dlopen → shinki_emu_query(3) → initialize →
  describe → open → input/control/state/frame → cancel → close`，
  能力只声明 `CAP_CPU_SURFACE`（RGBA8 CPU 帧），不声明文本钩子与渲染尺寸。
- 现行实现（2026-12-11 定版）：shim 作 libretro 前端，引擎线程跑
  `executeLabel()`，前端 ~60fps `retro_run()`；XRGB8888=BGRA8 直传宿主；
  Touch 绝对坐标输入。早期 GLES FBO 回读设计未采用。
- 音频：上游 SDL_mixer 已混音，shim 以 1 秒环形缓冲 + AudioQueue 输出 44100Hz s16 立体声；pause/close flush/stop，欠载填静音。关键节点与周期音频统计经 Shinki diagnostics 进宿主 `last_launch.log`（`[INFO][ons] SHINKI_EMU_ONS_*`）；视频未测。
- 同进程 stop+restart 重进已在模拟器验证，`reentrant=true`（真机待测）。
- GPL 合规：只出独立 `LilaONS.framework`，绝不静态链进主二进制；
  framework 内附 `LICENSES/GPL-2.0.txt` + `NOTICE` + `MODIFICATIONS.md`；
  App「关于」页的 GPL 声明位置见 `docs/ONS-PLAN.md §7`（步骤 7 未做）。

## 构建

`scripts/build_ons_ios.sh [aarch64-apple-ios|x86_64-apple-ios]`
——phase 3 已是真实构建路径（上游 libretro 端口 + deps 静态链接 +
shim 链接成 dylib，仅导出 `_shinki_emu_query`），依赖门槛不满足时
exit 2 并列明缺项。iOS 构建需要 macOS + Xcode。
