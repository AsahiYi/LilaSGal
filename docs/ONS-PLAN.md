# ONS（NScripter / ONScripter）接入方案 · 开工记录

> 2026-12-10 · 作者：DSH（苏苏）· 状态：**已接通可玩（2026-12-11，见 §8）**；fork 未建、音频已接（0.2.6 真机有声但卡，0.2.7 修复待真机确认）；项目已改名 AriaS by LilaS（2026-12-13，§15.21）
> 本文件是 ONS 接入的第一步：把边界、许可证义务、技术路线和验收写死，避免后面边做边改口径。§1–§7 为历史记录，实施状态以 §8 为准。

---

## 1. 为什么单独拿出来

ONS 是本项目**唯一有记录的 GPL 例外**（`docs/QK-ROADMAP.md` §1.1）。ONScripter 系（ONScripter / ONScripter-Jh / ONScripter-Yuri）均为 **GPL-2.0-or-later**。
要满足三条硬条件才允许进包：

1. **独立的 framework**：`LilaONS.framework`，不与其他引擎或 App 主体共享 GPL 代码；出问题只摘这一个模块。
2. **源码与修改公开**：仓库地址写进 App「关于」页；改动写成 `.patch` 并公开。
3. **包里带 GPL 文本 + 上游版权声明**（Ogapee / jh10001 / YuriSizuku）。

已落地：
- `engines/manifest.json` 增加 `ons` 条目：`framework_name=LilaONS`、`license=GPL-2.0-or-later`、`license_exception=true`、`enabled=false`（未编译前不参与发包）。
- `scripts/build_ons_ios.sh` 骨架（当前只打印待办，退出码 0）。

---

## 2. 技术路线（三个候选，按推荐度）

| 方案 | 做法 | 优点 | 风险 |
|---|---|---|---|
| **A（推荐）** | fork **ONScripter-Yuri**（或 ONScripter-Jh）→ 加一层 **Shinki ABI v3 shim**（`shinki_emu_query / open / control / frame`）→ 编成 `LilaONS.framework` | 与我们其它五个引擎完全同构；宿主不需要改 | 上游是 C++ + SDL 依赖，要剥掉 SDL（iOS 上自绘） |
| B | 把 onscripter 核心（脚本解释器 + 图像/音频）抽成静态库，shim 用 C++ 写 | 可控、体积小 | 工作量大，等于半个移植 |
| C | 参考 Aether 的实现思路（**只读思路，不抄代码**） | 有先例 | Aether 是 GPL，代码不能进我们仓库 |

**选 A**。理由：与现有五引擎的接线方式一致，宿主零改动；上游是 GPL 但本来就允许我们用，只要履行第 1 节的义务。

---

## 3. 分步计划

| 步 | 内容 | 验收 |
|---|---|---|
| 0 | ✅ manifest 条目 + 构建脚本骨架 + 本文件 | `enabled=false` 不参与打包 |
| 1 | fork 上游到 `Project-Shinkirou/LilaONS`，pin commit，写 `LICENSES/GPL-2.0.txt` + 上游 NOTICE | 仓库可 clone、license 文件在、commit 固定 |
| 2 | 剥 SDL：把窗口/音频/输入换成 Shinki 宿主提供的回调（与 krkr2 的做法一致） | 能编出 `.a`，无 SDL 符号 |
| 3 | 写 shim：`shinki_emu_query` 返回能力、`open(root)` 启动、`control` 处理暂停/输入、帧回调出 RGBA | `nm -gU LilaONS.framework/LilaONS \| grep shinki_emu_query` |
| 4 | 打包进 `out/engines/LilaONS-ios-{arm64,sim-x86_64}.tar.gz` | 两个产物都能被 App `dlopen` 成功 |
| 5 | detector 规则：`0.txt`/`nscript.dat`/`nscr_sec.dat`（**已有 80 分规则**，只需补测试） | 正例 1 个、反例 1 个 |
| 6 | 用 1 款真 ONS 游戏填 8 项验收（`docs/ENGINE-ACCEPTANCE.md`） | A1/A2 先过 |
| 7 | 「关于」页加 GPL 声明与源码链接；IPA 内附 GPL 全文 | 审阅 IPA 内容可见 |

> [Muse 2026-12-11] 步骤状态更新（原文表格保留，详述见 §7）：步骤 1 完成一半——
> 上游已选定并 pin（Yuri @ c8d053c1），`LICENSES/GPL-2.0.txt` + `NOTICE` +
> `MODIFICATIONS.md` 已落地在仓库内 `engines/ons/`；fork 本身未建，
> manifest `commit` 仍为 `PENDING`。步骤 2 只完成了接口设计
> （`engines/ons/shim/lilaons_host.h`），SDL 桩层实现待 fork 后在 macOS 上做。
> 步骤 3 完成骨架（`shinki_ons_shim.{h,cpp}`，Linux 语法检查通过），
> 未链接上游、未在 iOS 上编译。步骤 5 已完成（5 个 detector 测试，见 §7）。
> 步骤 4、6、7 未开始。

---

## 4. 与现有架构的接点

- **宿主**：`EngineRegistry` 按 `framework_name` 找 `LilaONS.framework`；`ShinkiEngineSession` 用同一套 `dlopen + query + open`。**无需改宿主**。
- **识别**：`rust/lilas-core/src/detector.rs` 已有 `onscripter` 规则（`0.txt` / `00.txt` / `nscript.dat` / `nscr_sec.dat` / `nscript.___` / `onscript.nt2|nt3`，80 分）。
- **打包**：`LilaONS.framework` 与其它框架并列放在 `LilaSGal.app/Frameworks/`。

---

## 5. 已知风险

| 风险 | 处理 |
|---|---|
| GPL 传染 | 只做成独立 framework，绝不静态链接进主二进制；`MODIFICATIONS.md` 记录改动 |
| 被投诉 | 预案：下架或移除 ONS 模块，其它引擎不受影响 |
| SDL 依赖 | 第 2 步的工作量核心；先跑通「无音频、无输入」的最小渲染，再补 |
| 体积 | ONS 游戏资源多为独立目录，不打包进 IPA；只加引擎本身 |

---

## 6. 下一步（明天的第一件事）

1. 决定 fork 哪个上游（Yuri / Jh / 原版），pin commit；
2. 建 `LilaONS` 仓库骨架，放 `LICENSES/GPL-2.0.txt`、`NOTICE`、`MODIFICATIONS.md`；
3. 跑通「编译出 `.a` 且无 SDL 符号」——这是第 2 步的验收。

> [Muse 2026-12-11] 上述三项的状态：(1) 已完成——选 Yuri，见 §7；
> (2) 完成一半——骨架文件已在仓库内 `engines/ons/`，fork 未建；
> (3) 未开始——需 macOS + fork，见 §7 下一步清单。

---

## 7. 2026-12-11 进展（Muse）：步骤 1 选型 + 步骤 2/3/5 骨架

### 7.1 步骤 1：上游选型（三方比选，均以 2026-12-11 的 GitHub API + 浅 clone 核实，不凭记忆）

| 上游 | 仓库 | 最后提交 | 状态 | 许可证 | 结论 |
|---|---|---|---|---|---|
| **Onscripter-Yuri（选定）** | `YuriSizuku/OnscripterYuri` | 2026-11-21（`c8d053c1`，v0.7.7） | 活跃（875 stars，71 forks） | GPL-2.0 | ✅ 选这个 |
| ONScripter-Jh | `jh10001/ONScripter-Jh` | GitHub 镜像只有 2 个提交（2022-07-18、2023-08-29）；原 Bitbucket 已 404 | 停滞的镜像 | GPL-2.0 | ❌ 不要 |
| ONScripter 原版 | `ogapee/onscripter` | 2024-01-22 | 低活跃（60 stars） | GPL-2.0 | ❌ 不要 |

选 Yuri 的理由（许可证三方相同，不影响选型）：
- 唯一仍在维护的分叉（2026-11-21 仍有提交）。
- 单一根 `CMakeLists.txt`（C++11），Android shared-lib 配置是 iOS framework
  的最近模板；`config_platform` 覆盖 Linux / Windows / Emscripten /
  Android / Darwin（macOS 桌面），**无 iOS 目标**——iOS 需新增 `config_ios()`。
- `src/onsyuri_libretro/`（`SDL_libretro.c`）已证明 SDL 可以被桩层替换。
- 默认 GBK 编码（无 `-enc` 时 `coding2utf16 = new GBK2UTF16()`），对中文游戏友好。
- 依赖（`vcpkg.json`）：SDL2 2.26.3、SDL2_ttf、SDL2_image、SDL2_mixer、
  Lua 5.4.4、libjpeg-turbo、bzip2、libogg。

真实布局（浅 clone 核实，检查用临时目录 `~/workspace/ons-upstream-check/yuri`，
不提交进仓库）：
- 入口 `src/onsyuri/onscripter_main.cpp`：全局 `ONScripter ons;`，
  `main()` 依次调 `ons.openScript() → ons.init() → ons.executeLabel()`
  （阻塞主循环）。fork 需把这段改成库入口 `lilaons_run_engine()`，跑在引擎线程。
- 画面：SDL_Window + SDL_Texture，经 `GlesRenderer`（USE_GLES）走 GLES2。
- `#if defined(IOS)` 代码引用了仓库里不存在的 ObjC 辅助文件
  （DataCopier / DataDownloader / ScriptSelector / MoviePlayer），
  上游 iOS 目前不可直接编译——不要以为上游已有 iOS 支持。
- pin：`upstream_commit = c8d053c1af1e80900974ee184d645b1bdf03bc74`
  （已写入 manifest ons 条目与 `engines/ons/NOTICE`）。

### 7.2 步骤 2/3：骨架文件清单

| 文件 | 内容 | 状态 |
|---|---|---|
| `engines/ons/LICENSES/GPL-2.0.txt` | GPL-2.0 官方文本（gnu.org，17984 字节） | ✅ |
| `engines/ons/NOTICE` | Ogapee / jh10001 / YuriSizuku 版权声明 | ✅ |
| `engines/ons/MODIFICATIONS.md` | 改动记录（选型记录 + 骨架记录，含记录格式模板） | ✅ |
| `engines/ons/README.md` | 骨架说明、shim 设计摘要、构建入口 | ✅ |
| `engines/ons/shim/shinki_ons_shim.h` | `shinki_emu_query` 声明 + 插件身份宏 | ✅ 语法检查通过 |
| `engines/ons/shim/shinki_ons_shim.cpp` | ABI v3 全表实现（见 7.3） | ✅ 语法检查通过 |
| `engines/ons/shim/lilaons_host.h` | SDL 桩层 ↔ shim 接口定义 + 最小渲染路径设计 | ✅ 语法检查通过 |
| `scripts/build_ons_ios.sh` | 改写：phase 0-2 真实，phase 3 TODO 退出码 2，phase 4 打包代码已写好待 phase 3 | ✅ `bash -n` 通过 |

### 7.3 步骤 3：shim 设计要点

- 全表实现 `ShinkiEmuCoreApi`（initialize / describe / probe / open /
  input / control / state / frame / cancel / close / extension），
  接口逐字对照 `shinki_emu_abi_v3.h`；宿主接线与其它引擎同构
  （`dlopen → query(3) → initialize → describe → open → … → close`）。
- `describe`：`family_id=onscripter`、`plugin_id=lilaons`、
  `version=0.1.0-shinki+onsyuri-c8d053c`、能力仅 `CAP_CPU_SURFACE`、
  formats 为 `0.txt / 00.txt / nscript.dat / nscr_sec.dat`、
  configuration 为空（`ons.encoding` 枚举字段是 TODO，见 shim 注释——
  主机的枚举值约定需先对一个已发版 Rust 引擎的 describe 确认，不猜）。
- `probe`：扫描游戏目录的 ONS 脚本文件名（与 detector.rs 同款），
  命中返回 `confidence_permyriad=8000`，否则 `NO_MATCH`。
- `open`：引擎线程跑阻塞主循环；单实例（上游全局 `ons`），二次 `open`
  在 `close()` 前返回 `INVALID_STATE`；未定义 `LILAONS_HAVE_ONS` 时
  `open()` 返回 `CORE_ERROR`（`lilaons.not_linked`），不假装成功。
- `frame`：双缓冲 + generation；有新帧报 `FRAME_READY`（CPU lease，
  release 为 no-op，buffer 归会话所有），否则 `FRAME_UNCHANGED`。
  阶段 1 无生产者，恒报 `UNCHANGED`（诚实，未伪造帧）。
- `input`：key / pointer / wheel 事件进 256 上限队列（溢出丢最旧），
  由桩层的 `SDL_PollEvent` 侧经 `lilaons_shim_poll_input()` 拉取。
- `control`：`PAUSE/RESUME` 置标志（上游 `GlesRenderer` 已有
  `pause()/resume()`）；`RETRY` 返回 `INVALID_STATE`（重入未验证，
  与 krkr2 会话 2 失败同类风险，不承诺）。
- `extension`：全部 `UNSUPPORTED`（module_owner 与 session_menu 待真实实现，
  绝不造假表）。

### 7.4 步骤 2：SDL 剥离设计（接口已定，实现待 fork）

见 `engines/ons/shim/lilaons_host.h` 全文注释。摘要：
- 桩层提供假的 SDL_Window / SDL_Renderer / SDL_Texture，背后是离屏 GLES
  FBO；每帧结束 `glReadPixels`（RGBA8 top-down）进 shim 双缓冲。
- 阶段 1：**无音频（空汇，`SDL_mixer` 调入桩层后丢弃）、无输入（队列已备好，
  待桩层拉取）、无视频（`setVideoOff()`）**——先跑通最小渲染路径。
- 待解决、不猜答案的问题（Q1–Q4 在 `lilaons_host.h` 末尾列出）：
  SDL 精确调用清单以首次链接时的未定义符号表为准；`glReadPixels`
  每帧成本需在真机上测；`SDL_Delay` 必须真 sleep；字体文件来源待定。

### 7.5 步骤 5：detector 测试（已完成）

`rust/lilas-core/src/detector.rs` 新增 5 个测试（`cargo test` 通过，见提交自检）：
正例 `0.txt` / `nscript.dat` / `nscr_sec.dat` 各 80 分；
双标记 `0.txt + nscript.dat` 封顶 100；反例（仅 readme.txt + cover.png）
为 unknown / 0。规则本身未改（80 分规则早已有）。

### 7.6 步骤 7：「关于」页 GPL 声明（未做，位置先定死）

- App「关于」页需加：LilaONS（NScripter / ONScripter）条目，注明
  GPL-2.0-or-later，附源码链接 `https://github.com/Project-Shinkirou/LilaONS`
  （fork 建好后该链接才有效；建好前不要写一个打不开的链接进 UI）。
- IPA 内附：`LilaONS.framework/LICENSE-GPL-2.0.txt` + `NOTICE` +
  `MODIFICATIONS.md`（构建脚本 phase 4 已写好这三步的拷贝）。
- 宿主代码不接 framework，直到真编出产物（本次未改任何宿主代码）。

### 7.7 未做清单（本次明确没做的）

- 未建 `Project-Shinkirou/LilaONS` fork（无组织权限确认，任务要求不硬建）；
  manifest `commit` 仍为 `PENDING`，`enabled=false`。
- 未实现 SDL 桩层、未写 `config_ios()`、未在 macOS/iOS 上编译、
  未编出 `LilaONS.framework`（Linux 无 Xcode，脚本 phase 3 诚实退出码 2）。
- 未做步骤 4（打包）、6（真游戏 8 项验收）、7（关于页）。
- 未用 clang 检查 shim（Linux 无 clang++；g++ 13.3 语法检查通过，macOS
  clang 检查待补）。

### 7.8 下一步清单（按顺序，下一位执行者照做）

1. 有组织权限的人在 GitHub 建 `Project-Shinkirou/LilaONS`，fork
   YuriSizuku/OnscripterYuri @ `c8d053c1`；建好后把 `engines/ons/` 内容
   移入 fork（LICENSES / NOTICE / MODIFICATIONS.md / shim/），manifest
   `ons.commit` pin 到 fork 的提交（绝不编造），`enabled` 仍保持 `false`。
2. 在 macOS 上跑 `scripts/build_ons_ios.sh`，实现 phase 3：
   fork 内加 `config_ios()` + SDL 桩层（按 `lilaons_host.h` 的 Q1–Q4），
   以 `nm` 无 SDL 符号 + `nm -gU` 见 `_shinki_emu_query` 为验收。
3. 产物进 `out/engines/LilaONS-ios-arm64.tar.gz` 后再做步骤 6：
   拿 1 款真 ONS 游戏填 `docs/ENGINE-ACCEPTANCE.md`（A1/A2 先过）。
4. 步骤 7：关于页 GPL 声明 + IPA 内附 GPL 全文，审阅 IPA 内容验证。

---

## 8. 实施状态（2026-12-11 傍晚，Muse）

路线 A 已落地，形态与 §3 原计划的差异如实记录：

- **架构**：shim 作 libretro 前端——上游 Onscripter-Yuri @c8d053c1 的 libretro 端口 + SDL_libretro 桩驱动 + deps 静态链接（无系统 SDL），不是 §7.4 设计的 GLES FBO 回读。引擎线程跑 `executeLabel()`，前端 ~60fps `retro_run()`；XRGB8888=BGRA8 直传宿主；Touch 绝对坐标输入。
- **步骤对照**：步骤 0/2/3/4/5 完成（manifest、SDL 桩、shim、模拟器+真机 framework 打包、detector 测试）；步骤 6 部分完成（合成 GBK 游戏 + 真游戏《妹调教日记》模拟器冒烟：渲染/点击/文字/重进；A1/A2 模拟器级，见 docs/ENGINE-ACCEPTANCE.md）；步骤 1 一半（上游 pin、GPL/NOTICE/MODIFICATIONS 在 `engines/ons/`，**fork Project-Shinkirou/LilaONS 未建，manifest commit 仍 PENDING**，源码=pin 上游+构建脚本补丁，改动记录在 engines/ons/MODIFICATIONS.md）；步骤 7 一半（IPA 内附 GPL/NOTICE/MODIFICATIONS 已做，App「关于」页源码链接待 fork 建好后补）。
- **manifest**：ons `enabled=true`、`reentrant=true`（模拟器同进程重进验证；真机待 Yi 测），0.2.5 (16) 已内置六引擎。
- **已知缺口**：Yi 真机测 0.2.6 有声但卡顿、日志界面不可见；0.2.7 已修（绝对 60Hz 节拍+预缓冲，模拟器 underrun 全程 0；日志浮层停留 4 秒），真机听感待 Yi 确认；真机横屏方向待验证；存读档未测；视频未测。0.2.9 改名版待 VM 恢复后编译出包。
- **下一步**：Yi 真机测 0.2.7 音频/日志 → 有组织权限后建 fork 并 pin commit → 关于页 GPL 链接。
