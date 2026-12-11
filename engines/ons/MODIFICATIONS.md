<!-- [Muse 2026-12-11] 新建，依据：docs/ONS-PLAN.md §1 第 2 条（改动写成 .patch 并公开）与 §5（MODIFICATIONS.md 记录改动）。
     本文件是 LilaONS 对上游 Onscripter-Yuri 的全部改动记录；现在只有选型记录，零代码改动。 -->

# LilaONS — Modifications to Upstream

> Upstream: [YuriSizuku/OnscripterYuri](https://github.com/YuriSizuku/OnscripterYuri)
> Upstream commit pinned: `c8d053c1af1e80900974ee184d645b1bdf03bc74` (2026-11-21)
> License: GPL-2.0-or-later. Every change below is published here and in
> the Project-Shinkirou/LilaONS fork once it exists (see NOTICE).
> The fork does not exist yet (2026-12-11); until then this file lives in
> the LilaSGal repo under `engines/ons/` and records intent + skeleton
> work, not fork commits. Never write a commit hash here that was not
> actually created in the fork.

## 记录格式（每条改动照此填，缺一不可）

| 字段 | 说明 |
|---|---|
| 日期 | YYYY-MM-DD |
| 作者 | 改动人 |
| 上游基线 | 上游 commit（改动基于哪个版本） |
| 改动文件 | 相对 fork 根目录的路径列表 |
| 原因 | 为什么必须改（不要只写“改了什么”） |
| 补丁 | `.patch` 文件在 fork 中的路径，或 “未生成 patch（原因）” |
| 回滚 | 如何撤销（`git revert <commit>` / 删除某文件 / 恢复某开关） |
| 验证 | 在哪台机器 / 哪个目标上验证过（`aarch64-apple-ios` / 模拟器 / 未验证） |

模板：

```markdown
### YYYY-MM-DD — 一句话标题
- 作者：
- 上游基线：
- 改动文件：
- 原因：
- 补丁：
- 回滚：
- 验证：
```

## 改动记录

### 2026-12-11 — 选型记录：上游定为 Onscripter-Yuri（无代码改动）
- 作者：Muse
- 上游基线：`c8d053c1af1e80900974ee184d645b1bdf03bc74`（2026-11-21）
- 改动文件：（无）
- 原因：三方比选（见 docs/ONS-PLAN.md §7）：Yuri 是唯一仍在维护的分叉
  （2026-11-21 仍有提交；Jh 的 GitHub 镜像只有 2 个提交、原 Bitbucket 已 404；
  Ogapee 原版最后提交 2024-01-22 且无 Android/web/libretro 工作）。
  Yuri 有单一根 CMakeLists.txt、Android shared-lib 配置（iOS framework 的
  最近模板）、libretro 端口（已证明 SDL 可以被桩层替换）、GBK 默认编码
  （对中文游戏友好）。许可证三方均为 GPL-2.0，选型不改变许可证义务。
- 补丁：无（未改代码）
- 回滚：不适用
- 验证：上游真实布局已通过 2026-12-11 的浅 clone 检查
  （`~/workspace/ons-upstream-check/yuri`，检查用临时目录，不提交进仓库）：
  根 CMakeLists.txt、src/onsyuri/ 约 35 个 .cpp、renderer/gles_renderer.cpp、
  src/onsyuri_libretro/（SDL_libretro.c 桩层）、vcpkg.json
  （sdl2 2.26.3 / sdl2-ttf / sdl2-image / sdl2-mixer / lua 5.4.4 / bzip2 /
  libjpeg-turbo / libogg）。无 iOS 构建目标：config_platform 只有
  Linux / Windows / Emscripten / Android / Darwin（macOS 桌面），iOS 需新增
  config_ios。`#if defined(IOS)` 代码引用了仓库里不存在的 ObjC 辅助文件
  （DataCopier / DataDownloader / ScriptSelector / MoviePlayer），上游 iOS
  目前不可直接编译。

### 2026-12-11 — 骨架：Shinki ABI v3 shim + 构建脚本（未接上游，待 fork）
- 作者：Muse
- 上游基线：`c8d053c1af1e80900974ee184d645b1bdf03bc74`（仅作 pin 记录，未改上游文件）
- 改动文件（LilaSGal 仓库内骨架，待移入 fork）：
  - `engines/ons/shim/shinki_ons_shim.h`（新建）
  - `engines/ons/shim/shinki_ons_shim.cpp`（新建）
  - `engines/ons/shim/lilaons_host.h`（新建：SDL 桩层 ↔ shim 的宿主回调接口定义）
  - `scripts/build_ons_ios.sh`（骨架改写：真实步骤 + TODO 门，见文件内注释）
  - `engines/ons/LICENSES/GPL-2.0.txt`（新建：gnu.org 官方文本，17984 字节）
  - `engines/ons/NOTICE`（新建）
  - `engines/ons/README.md`（新建）
  - `docs/ONS-PLAN.md §7`（新增进展记录）
  - `engines/manifest.json` ons 条目（补 `upstream_repo` / `upstream_commit`；`commit` 仍为 `PENDING`，`enabled` 仍为 `false`）
- 原因：先把 ABI 边界和 GPL 合规文件定死，再动上游代码，避免边做边改口径。
  shim 在未定义 `LILAONS_HAVE_ONS` 时不链接任何上游符号，`open()` 明确返回
  `CORE_ERROR`（`lilaons.not_linked`），不假装能跑。
- 补丁：无（骨架文件在 LilaSGal 仓库内，移入 fork 时再生成 patch）
- 回滚：`git revert` 本次提交即可；骨架与宿主零接线，删除 `engines/ons/` 不影响任何引擎
- 验证：Linux 自检——`g++ -std=c++17 -fsyntax-only` 通过 shim（见提交说明）；
  iOS 编译未验证（Linux 上无 Xcode，见 build 脚本 phase 4 TODO）。

### 2026-12-11 — LilaONS 真机/模拟器构建接通（0.2.5）
- 作者：Muse
- 上游基线：`c8d053c1af1e80900974ee184d645b1bdf03bc74`（Onscripter-Yuri，含 deps 子模块 pin）
- 架构：shim 作 libretro 前端（`src/onsyuri_libretro` + SDL_libretro 桩驱动 + deps 静态链接，
  无系统 SDL）；引擎独立线程跑 `executeLabel()`，前端线程 ~60fps `retro_run()`；
  XRGB8888 帧 = BGRA8 小端直传宿主；Touch 绝对坐标输入；音频 phase 1 为 null sink（无声）。
- 构建脚本对暂存源码副本的补丁（锚点校验+幂等，删块回滚）：
  1. 上游 C++ 以 `-Dexit=lilaons_exit` 编译，`libretro.cpp` game_main 加 catch-all 并通知 shim
     （endCommand/错误路径的 exit() 不再杀 App）。
  2. `deps/SDL_config.h` undef HAVE_GETAUXVAL/HAVE_MALLOC_H/HAVE_PTHREAD_SETNAME_NP（Linux 配置不适配 iOS）。
  3. lua `loslib.c` os.execute 改失败桩（iOS 无 system()）。
  4. `SDL_libretro.c` audio_run 先等 SDL_OpenAudioDevice 初始化完成再调 mixer 回调
     （原代码线程启动过早，work_buffer 为 NULL 时 SDL_memset 崩溃，模拟器实测）。
  5. `SDL_libretro.c` 新增 AudioClose：置 shutdown 并 join 音频线程
     （原驱动无 CloseDevice，SDL_Quit 后线程调已释放回调崩溃，模拟器实测）。
  6. 编译定义 SDL_IMAGE_USE_COMMON_BACKEND（Apple 默认 ImageIO 后端未编译，IMG_Load 缺失）。
- shim 内 SDL iOS 平台桩：SDL_IsIPad=false、SDL_OpenFPFromBundleOrFallback=fopen、
  SDL_IOS_JoystickDriver 21 槽全可调用 no-op（SDL_JoystickQuit 无检查调 Quit()）、
  SDL_SetMainReady()（宿主拥有 main，SDL iOS 否则拒绝 SDL_Init）。
- 验证：模拟器 x86_64 + 真机 arm64 framework 均构建成功（仅导出 _shinki_emu_query，
  包内含 GPL-2.0/NOTICE/MODIFICATIONS）；合成 GBK 游戏画面/文字/点击推进/干净退出回库/
  同进程重进通过；真 NScripter 游戏标题画面、START、对话推进通过。音频未出声（null sink）。
- 回滚：manifest ons.enabled=false 并移除 LilaONS.framework 即可，不影响其他引擎。

### 2026-12-11 — ONS 音频输出 + 调试日志（0.2.6）
- 作者：Muse
- 音频：`frontend_audio_batch()` 不再丢弃上游已混好的 44100Hz s16 交织立体声；shim 内 1 秒环形缓冲（生产者 frontend 线程、消费者 AudioQueue 回调，互斥保护，溢出丢最旧帧）+ 4 个 2048 帧 AudioQueue buffer 输出；欠载填静音；pause 时 AudioQueuePause + flush，resume 重启，close/unload 时 stop/dispose + flush，重进新建队列。不改 Shinki ABI、不改 Swift 宿主（宿主 AVAudioSession 与 AudioToolbox/CoreAudio 链接此前已备好）。
- 日志：shim 经 Shinki diagnostics sink 输出 `[INFO][ons] SHINKI_EMU_ONS_*` 到宿主 `last_launch.log`，覆盖 initialize/open、脚本与 .nsa/.sar 资源包清单、retro_init/load、首帧、首个输入、音频 start/首批/每 300 批统计（接收帧、非零占比、peak、渲染帧/非零采样、underrun/dropped/enqueue_errors、queue_running）、pause/resume、unload/finished/close；上游 libretro log 同步镜像为 `SHINKI_EMU_ONS_UPSTREAM`。周期统计约每 5 秒一行，不过量刷屏。
- 验证与真机结论见 `LilaSGalmemory.md` §15.17；模拟器听不到声音，以统计数据证明链路，真机是否有声待 Yi 确认。
