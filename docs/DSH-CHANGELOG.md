# DSH（苏苏）改动留痕

> 规则：工程仍以 Neon（[AGT-Neon]）为主线。苏苏只动**运行时代码**，不动 UI/设计；每处改动必须在本文件登记，并满足：
> 1. 代码内标记 `[DSH-PATCH-nn]` / `[DSH 20261208]`；
> 2. 提交信息前缀 `[dsh]`；
> 3. 每项写清「改了什么 / 为什么 / 怎么回滚」。
> 未登记的改动视为违规。

---

## 2026-12-08

### D1 · 研究资料区迁入工程目录（已执行）

| 项 | 内容 |
|---|---|
| 动作 | `D:\deepseekhs\YiyiYi\LilaSGal` → `E:\Antigravity\LilaSGal\research`（robocopy /MOVE） |
| 结果 | 84,765 文件 / 约 3.1 GB；D 侧原目录已移除 |
| 附带 | `.gitignore` 追加 `/research/`（避免 3.1 GB 进仓库） |
| 回滚 | 反向 robocopy 即可；`.gitignore` 删掉该两行 |

内容：`research\docs`（00~09 十篇）、`research\src`（16 个参考仓库）、`research\re`（逆向产物）、`research\tools`（取证脚本 + GDRE）、`research\artifacts`（Apex 成品包与解包件）、`research\README.md`。

### D2 · Patch #24：iOS 图形缓存上限 512MB → 192MB（**已落盘，正在出包**）

| 项 | 内容 |
|---|---|
| 目标文件 | `scripts/build_krkr2_ios.sh`（新增第 24 段；引擎源码在构建时克隆，不入库） |
| 上游位置 | `cpp/core/visual/GraphicsLoaderIntf.cpp` L2443-2444（commit `70a2b754`） |
| 做法 | `#ifdef TVP_PLATFORM_IOS` 下封顶 **192 MB** + 一行 `TVPAddLog("…DSH-PATCH-24…")` 作为门禁标记；桌面保持 512 MB |
| 门禁 | 链接后 `required` 列表新增 `"SHINKI_EMU_KRKR_DBG DSH-PATCH-24"`（漏打即构建失败） |
| 本地校验 | `bash -n` 通过；首次构建日志确认 `[krkr2] Patched cpp/core/visual/GraphicsLoaderIntf.cpp: iOS: cap TVPGraphicCacheLimit at 192MB` |
| 回滚 | 删除第 24 段 + 门禁那一行，重编 krkr2 |

> 构建环境备注（给后来者）：VM 的 `pkg-config` 在 `~/tools/bin`（vcpkg 的 `vcpkg_fixup_pkgconfig` 会硬找它）；GitHub 依赖下载需要反向代理隧道 `ssh -R 17897:127.0.0.1:7897` + `http_proxy=http://127.0.0.1:17897`；`LILAS_ENGINE_WORK_DIR` 决定 vcpkg install-root 哈希，换目录会触发 113 包全量重编（约 30 分钟），日常沿用默认 `build/engines/krkr2` 即可复用旧缓存。

### D3 · 版本号 `0.1.3 (4) → 0.1.4 (5)`（已落盘）

四处同步完成：`ios/project.yml`（`MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`）、`rust/Cargo.toml`、`ios/LilaSGal/Bridge/LilaSCoreBridge.swift`、`ios/LilaSGal/Services/CoverMetadataService.swift`（3 处 UA）；远端复核 `MARKETING_VERSION: "0.1.4"` / `CURRENT_PROJECT_VERSION: "5"`。

---

## 约定（给后来者）

- 任何 `[dsh]` 提交都必须能在本文件找到对应条目，否则可以整笔 revert。
- 苏苏不碰 SwiftUI 布局、颜色、动效与产品文案；只改引擎/运行时/构建链。
- 与 Neon 的分工：Neon 回归后以 Neon 的设计与版本节奏为准，苏苏的改动可整体保留或按条目回滚。
### D4 · Patch #25：teardown 失败后不再永久锁死（已落盘，已随 0.1.4 出包）

| 项 | 内容 |
|---|---|
| 症状 | 退出一次后（`system_uninit` 抛 TJS 异常 → `runtime_poisoned=true`），之后每次点「开始游戏」都返回 `KRKR_PREVIOUS_TEARDOWN_FAILED`（status=3），只能杀 App 重开 |
| 文件 | `ios/LilaSGal/Engine/ShinkiEngineSession.swift`（+18 行） |
| 做法 | 新增 `ShinkiCoreLoader.evictAll()`：`dlclose` 常驻 core 并清空 `loaded`；在 `stop()` 的 `closeStatus != ShinkiEmuOK` 分支调用。卸载 framework 后下一次 `dlopen` 重置静态区，等价软重启 |
| 标记 | 代码内 `[DSH-PATCH-25]`，日志行 `[DSH-PATCH-25] evict resident core: <name>` |
| 回滚 | 删掉 `evictAll()` 与 `stop()` 里的那行调用 |
| 局限 | 这是「解除锁死」的兜底，不修 TJS 异常根因；根因需在 `shutdown()` 里打 `eTJS::GetTrace()` 才能定位（未做） |

### D2 结果 · 0.1.4 (5) 已出包（2026-12-08）

| 项 | 值 |
|---|---|
| IPA | `out/LilaSGal-unsigned.ipa` **88,052,840 B** |
| SHA-256 | `e562c4742262866831c069c56213b68b775b40df01588f79bf16c36793ff88b2`（VM 与 Windows 两侧一致） |
| 版本 | `Info.plist` = **0.1.4 (5)** |
| 签名 | 主程序 + 5 个框架（krkr2 / siglus_rs / ethornell_rs / rfvp / sena_rs）全部 `LC_CODE_SIGNATURE` ✅ |
| 门禁 | 22 项插件/字符串全过 + **`[DSH-PATCH-24]` 源码级断言**（`grep "192 * 1024 * 1024"`）通过 |
| 直链 | `http://192.168.86.2:8800/LilaSGal-unsigned.ipa` → HTTP 200 / 88,052,840 B（8800 服务曾掉线，已用 `python -m http.server 8800` 在原目录重启） |
| 提交 | `70a718c [dsh] …`（**未 push**，按模式①） |

> 构建踩坑补充：`TVPAddLog` 在 iOS 嵌入式构建里是**空宏**，写进去的标记字符串不会进二进制 → 不能做字符串门禁；已改为「patch 后 grep 源码常量」的构建期断言。

### D5 · [DSH-AUTO-MODAL] 自动确认提示类弹窗（0.1.5 起）

| 项 | 内容 |
|---|---|
| 位置 | `设置 → 游戏体验 → 自动确认游戏提示`（默认关） |
| 逻辑 | `EngineModalPrompt.isInformational`：标题含 Information/提示/情報，且正文不含 exception/失败/error 才自动点第一个按钮 |
| 触发点 | `PlayerContainerView.handleAutoModalIfNeeded()`（真机 + 模拟器；模拟器另可用 `LILAS_SIM_AUTO_MODAL=1` 强制） |
| 实测 | 模拟器日志出现 `[DSH-AUTO-MODAL] auto-confirm …`，游戏那句「本资源完全免费…」不再挡手 |
| **交接 Neon** | **这张设置卡片的 UI（位置、文案、图标、配色、分组）由 Neon 重做**；苏苏只留逻辑与最小卡片，代码里已标 `TODO(Neon)` |
| 回滚 | 设置里关掉即可；彻底回滚删 `gameplayCard` 与 `handleAutoModalIfNeeded()` |

### D6 · krkr2 二次初始化：根因链与诊断补丁（2026-12-09 夜）

| 补丁 | 内容 | 结论 |
|---|---|---|
| `[DSH-PATCH-25c]` | `evictAll()` 记录 `dlclose` 返回值 | `dlclose_rc=0` 但行为等同「未卸载」→ framework 含 ObjC 类，macOS 不允许真正卸载 image，framework 内 static（`TVPSystemUninitCalled` 等）跨会话残留 |
| `[DSH-PATCH-26]` | `TVPSystemUninit()` 前跑两轮 `DoGarbageCollection()` | 第一次 `stop()` 已经是干净的（`cleanup_failed=false`），GC 不是瓶颈 |
| `[DSH-PATCH-27]` | shutdown 失败时打印 `eTJSScriptError::GetTrace()` | 普通 `eTJS` 无 trace（`dynamic_cast` 失败），日志 `trace=` 为空 |
| `[DSH-PATCH-28]` | `TJS_E_ACCESSDENYED` 抛出点附加 `[member=…]` | 二次 init 崩在 `System.debugWindowEnabled` 只读写入（`eTJSAccessDenyed`） |

**根因链（实测）**：第一次会话正常 → `stop()` 干净、`close() OK` → `dlclose` 无法真正卸载 → 第二次 `TVPSystemInit` 带着残留 static 起 VM → 游戏 `startup.tjs` 里 `menus.tjs finalize` 取到 nullptr → fallback `system/Initialize.tjs` 写 `System.debugWindowEnabled` 撞只读 → `open()` status=7 → 之后 `runtime_poisoned` 置位再开变 status=3。

**已具备的复现能力**：模拟器环境变量 `LILAS_SIM_REOPEN_LOOP=<n>`（`[DSH-SIM-LOOP]`），5 秒自动复现，无需人工点击。

**下一步方向（待主人拍板）**：① 让 `TVPSystemInit` 在残留 static 下安全重建（根治，工作量大）；② 「退出到库 = 暂停保活，不销毁引擎」（半小时可落地，规避二次 init）。

### D7 · 其余四个引擎开始接入（2026-12-09 夜）

| 补丁 | 文件 | 作用 |
|---|---|---|
| `[DSH-PATCH-E1]` | `scripts/build_shinki_rust_engine_ios.sh` | 引擎仓库自带 `.shinki/core-ci.py` 用了 python 3.10 `match/case`，VM 只有 3.9 → checkout 后自动降级成 `if/elif` |
| `[DSH-PATCH-E2]` | 同上 | `core-ci.py` 只允许 x86_64→aarch64 **macOS** 交叉；把 `aarch64-apple-ios` / `x86_64-apple-ios` 纳入 cross 白名单（Intel Mac 上交叉编 iOS 已验证可行） |

构建入口：`bash scripts/build_shinki_rust_engine_ios.sh siglus|ethornell|fvp|softpal`（commit 由 `engines/manifest.json` pin）。

### D8 · siglus_rs 设备版首次构建成功 + 四个 Rust 引擎模拟器版开编（2026-12-09 00:1x）

| 项 | 结果 |
|---|---|
| siglus_rs（arm64 设备） | ✅ `out/engines/siglus_rs-ios-arm64.tar.gz`（10 MB），framework 内 `shinki_emu_query` 导出、`@rpath/siglus_rs.framework/siglus_rs` 正确 |
| 排障记录 | 首次失败是 `python3 -c` 取 `cargo.jsonl` 时的瞬时错误（同命令重跑即过）；`[DSH-PATCH-E1]`（py3.9 降级）与 `[DSH-PATCH-E2]`（iOS 交叉白名单）是真正的两道门 |
| 设备侧 framework 复核 | krkr2 / siglus_rs / ethornell_rs / rfvp / sena_rs 五个全部 `arm64` + `shinki_emu_query` 导出，IPA 里也都在（`LC_CODE_SIGNATURE` 全绿） |
| 模拟器版 | 新增 `[DSH-PATCH-E3]`：`build_shinki_rust_engine_ios.sh` 支持 `LILAS_ENGINE_TARGET=x86_64-apple-ios`，产物落到 `ios/Vendor/SimFrameworks`、asset 名 `*-ios-sim-x86_64.tar.gz`、Info.plist 平台切 `iPhoneSimulator`；驱动脚本 `~/sim_engines.sh` 顺序编 ethornell → fvp → softpal → siglus |

### D9 · krkr2 二次进入：排除「uninit 丢状态」，锁定「open() 本身不可重入」（2026-12-09 00:3x）

三组对照实验（全部用 `LILAS_SIM_REOPEN_LOOP` 自动跑，日志 `last_launch.log`）：

| 实验 | 开关 | 第二次 `open()` |
|---|---|---|
| A 正常路径（uninit + dlclose + dlopen） | — | ❌ `initialize.tjs` 撞只读 `debugWindowEnabled`（status=7） |
| B 跳过 uninit（引擎保活）+ 仍 dlclose | `LILAS_SKIP_UNINIT=1` | ❌ 同 A：镜像卸不掉 + 二次 init 双初始化 |
| C 跳过 uninit + 不卸载 core（真正复用） | `LILAS_SKIP_UNINIT=1` + `LILAS_NO_EVICT=1` | ❌ **仍然**同 A，日志 `Reuse resident core: krkr2` 后直接 `APP_EXCEPTION [member=debugWindowEnabled]` |

**结论**：问题不在「teardown 丢状态」，而是 **`open()`（跑游戏 `system/Initialize.tjs`）在同一进程里第二次执行必然失败**——那份脚本把某个属性写成 getter-only 之后再次赋值就抛 `eTJSAccessDenyed`。所以「保活不销毁」这条捷径**无效**（实验 C 直接证伪）。

**下一条假设（已落地待验，`[DSH-PATCH-30]`）**：只销毁 TJS VM、保留图形/音频/系统层（`LILAS_UNINIT_VM_ONLY=1` → `TVPUninitScriptEngine()` 代替 `TVPSystemUninit()`），下次 `open()` 让 `TVPInitScriptEngine` 重建一个**全新 VM**（脚本全局都是干净的），从而既不做全量 system re-init、也不用重跑旧 VM。

补丁清单（本轮新增）：`[DSH-PATCH-29]`（skip-uninit 诊断）、`[DSH-PATCH-25d]`（LILAS_NO_EVICT 保留常驻 core）、`[DSH-PATCH-30]`（VM-only teardown）。

### D10 · 引擎构建矩阵（2026-12-09 01:0x）与 krkr2 实验收束

**模拟器（x86_64）构建结果**

| 引擎 | 结果 | 卡点 |
|---|---|---|
| softpal (sena_rs) | ✅ `sena_rs-ios-sim-x86_64.tar.gz` | — |
| ethornell | ❌ | 依赖 `ruffle_core` 的 build.rs 需要 **JDK**（`playerglobal` 编译）；已装 Temurin 17 到 `~/tools/jdk`，并加 `[DSH-PATCH-E4]` 自动接 `JAVA_HOME`，待重跑 |
| fvp (rfvp) | ❌ | `roukaku-libass` → vcpkg `vcpkg-tool-meson:x64-osx` BUILD_FAILED（vcpkg 需要 meson/ninja 宿主工具，网络/工具链问题） |
| siglus | ❌ | 待看日志（`out/vm_sim_engines.log` 3972 行起） |

**设备（arm64）框架**：五个全绿（krkr2 / siglus_rs / ethornell_rs / rfvp / sena_rs）。

**krkr2 二次进入：实验收束**

| 实验 | 结果 |
|---|---|
| A 默认（uninit + dlclose + dlopen） | ❌ `initialize.tjs` → `[member=debugWindowEnabled]` 只读 |
| B 跳过 uninit + dlclose | ❌ 同上 |
| C 跳过 uninit + 不卸载（真复用 `Reuse resident core`） | ❌ 同上 |
| D 只销毁 VM + 不卸载 core（`[DSH-PATCH-30]`，`TVPUninitScriptEngine()`） | ❌ 同上（日志 16956 `APP_EXCEPTION`） |

四次对照说明：**问题不在 teardown，也不在 framework 卸载，而是同一进程里第二次跑游戏 `system/Initialize.tjs` 必然撞只读属性**。下一步需要的是游戏脚本原文（`data.xp3` 是加密/自定义 XP3，写了 `tools/xp3dump.py` 解析器但该包 chunk 结构与标准不符），或从引擎侧把 `System` 的属性写入改成容错（把 `TJS_E_ACCESSDENYED` 的写降级成 warn）。

> 备注：磁盘一度只剩 2.1 GiB，已清掉 `build/engines/*/cargo-target`、`report/` 与陈旧 `build/engines/krkr2`，现 9.2 GiB 可用。

### D11 · 模拟器引擎构建：三个卡点全部定位并各配一个补丁（2026-12-09 01:0x）

| 卡点 | 根因 | 补丁 |
|---|---|---|
| ethornell ❌ | 依赖链 `ruffle_core` 的 build.rs 要 **javac** 生成 playerglobal | 已装 Temurin JDK 17 → `~/tools/jdk`；`[DSH-PATCH-E4]` 自动 `JAVA_HOME` + PATH |
| fvp ❌ | vcpkg 的 `vcpkg-tool-meson` 要求 **python ≥ 3.10**，VM 只有 3.9.6 | 装了 standalone CPython **3.12.16** → `~/tools/py312`；`[DSH-PATCH-E6]` 把它放到 PATH 首位并导出 `VCPKG_PYTHON3`/`PYTHON3` |
| siglus ❌ | `core-ci.py` 的 `verify_cross_macos` 硬校验产物是 **thin ARM64**，x86_64 模拟器必失败 | `[DSH-PATCH-E5]` 改成按 `--target` 校验架构（aarch64→arm64、x86_64→x86_64） |

状态：ethornell 正在用 JDK 重编（ruffle 依赖树大，预计 15+ 分钟）；siglus 排队；fvp 待 ethornell 结束后用 py312 重跑。

### D12 · `[DSH-PATCH-31]` 起效：二次进入的错误从「只读属性」变成「音频初始化崩溃」（2026-12-09 01:1x）

| 项 | 内容 |
|---|---|
| 补丁 | `[DSH-PATCH-31]`：`TVPBeginSystemSession()` 里 `TVPAtExitInfos->clear()`（每个会话重新注册 at-exit 回调，避免上一会话的回调二次执行造成双释放） |
| 现象变化 | 加补丁前：第二次 `open()` → `initialize.tjs` 写 `System.debugWindowEnabled` 撞只读（status=7）；加补丁后：**第一次 open 正常（1920x1080，`open() OK`）**，退出再进时不再报只读，而是**崩溃在 `tTJSNI_WaveSoundBuffer::Open` → `TVPInitDirectSound`**（符号化栈已抓到，见 `last_launch.log`） |
| 解读 | 「at-exit 回调重复执行」确实是二次 init 毒化的一环（已修掉）；下一层是**音频子系统**在第二会话重入时炸——`TVPInitDirectSound` 没有对应的 per-session 反初始化，或 SoundBuffer 的 native 实例跨会话残留 |
| 环境补记 | 期间 VM 的 **Metal Toolchain 组件消失**（`DVTDownloads` 为 0B），导致 `xcodebuild` 报 `cannot execute tool 'metal'`；已用 `xcodebuild -downloadComponent MetalToolchain` 重新装回，模拟器 App 恢复可编 |
| 环境补记 2 | 反向代理隧道（`ssh -R 17897`）会随宿主侧 job 一起死，死了会让 `git fetch` 失败并中断引擎构建；现在构建统一用「前台 ssh + 工具后台 job」跑，不再依赖 nohup |

**下一步（明确）**：给音频子系统补 per-session 清理（`TVPUninitDirectSound()` / 或 `WaveSoundBuffer` 实例表在 `TVPBeginSystemSession` 时清空），然后复用 `LILAS_SIM_REOPEN_LOOP` 复跑；目标是第二次 `open()` 也打印 `open() OK`。

### D13 · 模拟器引擎：ethornell / siglus 编成，fvp 在编；krkr2 二次进入再推进一层（2026-12-09 01:4x）

| 引擎（x86_64 模拟器） | 结果 |
|---|---|
| softpal (sena_rs) | ✅ 早前已出 |
| **ethornell** | ✅ `ethornell_rs-ios-sim-x86_64.tar.gz`（12 MB）——`[DSH-PATCH-E4]` 的 JDK 生效 |
| **siglus** | ✅ `siglus_rs-ios-sim-x86_64.tar.gz`（10 MB）——`[DSH-PATCH-E5]` 的架构感知校验生效 |
| fvp (rfvp) | ⏳ 用 `[DSH-PATCH-E6]` 的 py312 在编（vcpkg 的 meson 工具要求 python≥3.10） |

**新增基础设施补丁**

| 补丁 | 内容 |
|---|---|
| `[DSH-PATCH-E7]` | 引擎构建脚本的 `git fetch` 加 `git cat-file -e` 前置判断：commit 已在本地就不联网（代理不稳时不再中断构建） |
| `[DSH-PATCH-33]` | 同上，作用于 `build_krkr2_ios.sh` 的两处 fetch |
| `[DSH-PATCH-34]` | `git submodule update` 失败降级为 WARN（离线构建不中断） |

**krkr2 二次进入：又推进一层**

- `[DSH-PATCH-32]`：`TVPInitDirectSound()` 里把 `TVPDirectSoundShutdown` 复位（该标志是进程级、由 at-exit 处理器置 true，第二会话会静默跳过音频初始化）
- 现象：第二次 `open()` 不再崩在 `WaveSoundBuffer::Open`，改为 **SIGSEGV in `tTVPApplication::Run` → `TVPMainScene::update` → `doStartup`**（符号化栈已抓）
- 解读：音频这一层已过；下一层是 `TVPMainScene` 的启动路径仍在复用上一会话的静态状态。继续按「每修一层就复跑 `LILAS_SIM_REOPEN_LOOP`」推进。

**环境**：宿主 Clash Verge 之前没在跑（只剩 service），`127.0.0.1:7897` 无监听 → 构建里的 vcpkg/上游 clone 全断；已启动 `D:\clashvpn\Clash Verge\clash-verge.exe`，代理恢复（VM 侧 `proxy_http=200`）。

### D14 · `[DSH-PATCH-35/36]`：SEGV 定位到 `SystemWatchTimerTimer()`，窗口静态量复位后不再崩（2026-12-09 02:0x）

| 补丁 | 内容 | 效果 |
|---|---|---|
| `[DSH-PATCH-35]` | 在 `tTVPApplication::Run()` 里加打点（ProcessMessages / SystemWatchTimerTimer 前后） | 抓到第二会话最后一条是 `DSH-RUN before SystemWatchTimerTimer`，崩溃点在 `SystemWatchTimerTimer()` 内部（不是 ProcessMessages） |
| `[DSH-PATCH-36]` | 新增 `TVPResetWindowSession()`（`TVPWindowVector.clear()` + `TVPMainWindow = nullptr`），在 `TVPBeginSystemSession()` 里调用 | **SEGV 消失**；第二会话不再崩在 `Run()`，回到脚本层 |

**当前失败点（回到第 1 层）**：第二次 `open()` → 游戏 `system/Initialize.tjs` 写 `System.debugWindowEnabled` 仍然报 `eTJSAccessDenyed`（只读）。

**为什么 #31 没完全解决**：`[DSH-PATCH-31]` 清的是 at-exit 回调表，解决的是「会话级回调重复执行」；而 `debugWindowEnabled` 这个属性看起来是**跨 VM 仍存活**的（`tjsNative::NativeClassNames` 是函数内 static、`tTJSNC_System::ClassID` 也是 static，native class 的注册表不随 VM 销毁）。下一层要验证的是：`TVPCreateNativeClass_System()` 每次是否返回**新对象**、以及 `System` 上的动态属性是否在上一会话被写成 getter-only 后残留。

复现命令（不变）：
```bash
SIMCTL_CHILD_LILAS_SIM_AUTO_GAME=星光 SIMCTL_CHILD_LILAS_SIM_AUTO_MODAL=1 \
SIMCTL_CHILD_LILAS_SIM_REOPEN_LOOP=1 xcrun simctl launch --terminate-running-process booted com.lilasgal.app
```

### D15 · `[DSH-PATCH-37]` 试错并回滚：吞掉 `TJS_E_ACCESSDENYED` 会让 KAG 死循环重试（2026-12-09 02:3x）

| 项 | 内容 |
|---|---|
| 做法 | 在 `TJSThrowFrom_tjs_error` 的 `TJS_E_ACCESSDENYED` 分支里，对 `debugWindowEnabled` 只 warn 不抛 |
| 结果 | 不再抛错，但日志被同一条 warn 刷屏（每秒上千条）→ KAG 的 `initialize.tjs` 在**反复重试**这次赋值（写完读回校验失败 → 再写），等于死循环 |
| 处理 | **已回滚**（脚本里保留一行 `# [DSH-PATCH-37] ROLLED BACK` 标记，记录原因） |
| 结论 | 「吞异常」不是解法，必须让属性真的可写，或让第二次会话拿到**新建的 `System` 类对象** |

**由此推出的关键假设（下一轮验证）**：第一次会话里 `System.debugWindowEnabled` 不存在 → `PropSet(MEMBERENSURE)` 凭空创建（可写）；第二次会话它**已存在且是 getter-only** → 说明 native class 的**类对象被跨会话缓存复用**了（`tjsNative::NativeClassNames` 与 `tTJSNC_System::ClassID` 都是 static，注册表不随 VM 销毁）。
验证方法：在 `TVPInitScriptEngine()` 里打印 `TVPCreateNativeClass_System()` 返回的指针，比较两次会话是否同一个。

### D16 · 假设被证伪：`System` 类对象**每次会话都是新对象**；真正的首个错误是 `startup.tjs`（2026-12-09 02:3x）

用 `[DSH-PATCH-38/38b]` 把 `System` native class 的对象指针写进持久文件（`Documents/dsh-system-ptr.log`，因为诊断日志每会话会被截断）：

```
SystemClass=0x600003534160      ← 会话 1
SystemClass=0x60000354ab50      ← 会话 2（不同地址）
```

**结论**：类对象没有跨会话复用 → 之前「native class 缓存」的假设不成立。

**真正的失败顺序**（重新梳理日志）：
1. 会话 1：`startup.tjs` 成功 → 游戏进入正文；`initialize.tjs` **从未执行**
2. 会话 2：`startup.tjs` 抛错（`menus.tjs(1)[(function) finalize]` 访问 null）→ 引擎走 **fallback**
3. fallback 执行 `system/Initialize.tjs` —— 这份脚本是给另一版本 KAG 写的，在本地引擎上写 `System.debugWindowEnabled` 撞只读 → 才出现 `eTJSAccessDenyed`

也就是说：**只读属性是 fallback 的次生现象，真正的根因是会话 2 的 `startup.tjs` 在 finalize 阶段炸**。

**下一步（明确）**：给 `startup.tjs` 的失败路径加 `eTJSScriptError` trace（`[DSH-PATCH-27]` 只覆盖 shutdown），抓出具体是哪个全局/对象为 null；同时确认这些 finalize 对象是不是上一次会话遗留（若是，需要在 `TVPUninitScriptEngine()` 里彻底清引用）。

补丁现状：#35/#36 保留（修 SEGV），#37 已回滚，**#38/38b 只做诊断，不改变行为**。

### D17 · 0.1.8 (9)：会话保活（`GameSessionKeeper`）——绕开 krkr2 同进程二次初始化（2026-12-09 03:4x）

**背景**：krkr2 的脚本层不支持同一进程里第二次 `open()`（D16 已证：`System` 类对象每次都是新对象，只读属性是 fallback 次生现象，真正的首错是第二次 `startup.tjs` 在 `override.tjs → KAGWindow_createMyMenus` 访问 null）。在拿到游戏脚本原文或引擎侧根治之前，先用**产品层保活**保证用户体验。

| 项 | 设计 |
|---|---|
| 新文件 | `ios/LilaSGal/Engine/GameSessionKeeper.swift` |
| 行为 | 「返回游戏库」时**不 stop**：`setPaused(true)` + 把会话与 security-scope 交给 keeper；再次进入同一游戏时用 `init(adoptedSession:)` 注入同一会话 → `setPaused(false)` 直接恢复，**不跑第二次 startup** |
| 失效条件 | 换另一个游戏 / App 后台被杀 / `keeper.drop()` 被调用时，才真正 `stop()` |
| 注入点 | `LibraryView` 传 `adoptedSession: GameSessionKeeper.shared.peek(key:)`；`PlayerContainerView` 自定义 `init` 用 `StateObject(wrappedValue:)` 接收（`@StateObject` 是 get-only，不能运行时替换） |
| 代价 | 退出到库后引擎仍占内存（约 600 MB），直到切游戏或被杀 |
| 版本 | `0.1.7 (8)` → **`0.1.8 (9)`**；IPA 88,065,775 B，SHA-256 `2b6e4d025cfaae338a1a5b775658e373a8aef92d8197fa936144f912f24e4098` |

> 这条不是根因修复，是**用户可用的兜底**。根因仍待：①游戏脚本原文（`data.xp3` 非标准 XP3）②或在 `TVPUninitScriptEngine()` 里彻底清跨会话引用后重试二次启动。

### D18 · 0.1.8 模拟器验证通过；fvp 模拟器版仍被 vcpkg 卡住（2026-12-09 03:5x）

| 项 | 结果 |
|---|---|
| 0.1.8 (9) 模拟器 App | ✅ 重编 + 安装 + 启动成功（`install_exit=0` / `launch_exit=0`），日志出现 `DSH-RUN` 循环 → 引擎在跑 |
| fvp（rfvp）模拟器版 | ❌ 仍失败：`roukaku-libass` 的 build.rs 调 vcpkg，vcpkg **自己崩了**（`internal error: src/vcpkg/base/files.cpp(1438): vcpkg has crashed`），随后 `wgpu / image / egui` 连锁失败 |
| 判断 | 不是 python3.12 的问题（那条已过），而是 vcpkg 在 6 GB 内存 / 高并发下崩；可尝试 `VCPKG_CONCURRENCY=2` 或复用已有 vcpkg 目录再重试——留作白天 |
| 其它四引擎模拟器 | softpal / ethornell / siglus / krkr2 全部 ✅ |

> 保活版 0.1.8 的「返回游戏库 → 再进入」需要手点验证，夜间无法自动化（无 UI 点击通道），留给主人早上试。

### D19 · 五个引擎的模拟器版全部编成（含 fvp），App 已嵌入并启动（2026-12-09 04:0x）

| 引擎（x86_64 模拟器，`ios/Vendor/SimFrameworks/`） | arch | ABI | 大小 |
|---|---|---|---|
| krkr2 | x86_64 | ✅ `_shinki_emu_query` | 55,270,744 |
| siglus_rs | x86_64 | ✅ | 26,120,464 |
| ethornell_rs | x86_64 | ✅ | 33,435,512 |
| **rfvp** | x86_64 | ✅ | 46,569,576 |
| sena_rs | x86_64 | ✅ | 21,714,320 |

**fvp 这次是怎么过的**：不是代码问题，是环境——
1. 磁盘先被我清干净（此前 `No space left on device` 让 `git`/vcpkg 全挂）
2. 用 `VCPKG_MAX_CONCURRENCY=1` + `VCPKG_ROOT=~/.cache/shinki-krkr2-work/vcpkg`（复用已有 vcpkg，不再现 clone；上一次 vcpkg 崩溃 `files.cpp(1438)` 就是并发/内存压力）
3. py312 与 rustup 垫片照旧生效

产物：`out/engines/rfvp-ios-sim-x86_64.tar.gz`（21 MB）；App 里五个 framework 全部嵌入成功，`simctl install` + `launch` 均 0。

> 剩下的验证是「每个引擎配一个对应格式的游戏跑通」，需要外部测试资源（`touchgal.ink` 从宿主直连/代理均不通，待白天处理）。

### D20 · 设备侧 tarball 补齐：ethornell ✅；softpal 被磁盘卡断；新增 `[DSH-PATCH-E9]`（2026-12-09 04:1x）

| 项 | 内容 |
|---|---|
| ethornell（arm64 设备） | ✅ `out/engines/ethornell_rs-ios-arm64.tar.gz`（11 MB）——`~/tools/bin/rustup` 垫片升到 v2（连 `rustup target add aarch64-apple-ios`（无 `--toolchain`）也识别“已安装”直接返回 0） |
| softpal（sena_rs 设备） | 先被 `core-ci.py` 的交叉守卫拦（该仓库只有 `if host != expected_host` 简单形态）→ 新增 `[DSH-PATCH-E9]` 放宽 Intel-mac 编 iOS；再跑时被 **磁盘写满** 打断（`No space left on device`） |
| 磁盘 | 又清了一次 `build/engines/*/cargo-target`，从 130 MB 恢复到 6.0 GiB。**结论：每编完一个引擎必须立刻删它的 cargo-target**（已写进手册） |

> 设备侧 framework 本来就有（Neon 早期构建，且 0.1.8 的 IPA 里五个都在），这里补的是 `out/engines/*-ios-arm64.tar.gz` 发布资产；CI 也会自己生成，所以非阻塞项。

### D21 · 引擎产物矩阵补齐到 5×2（设备 + 模拟器各一份）（2026-12-09 04:0x）

`out/engines/` 现在 10 个 tarball 全齐：

| 引擎 | 设备 arm64 | 模拟器 x86_64 |
|---|---|---|
| krkr2 | ✅ 32 MB | ✅ 35 MB |
| siglus_rs | ✅ 10 MB | ✅ 10 MB |
| ethornell_rs | ✅ 11 MB | ✅ 12 MB |
| rfvp | ✅ 21 MB | ✅ 21 MB |
| sena_rs(softpal) | ✅ 8.7 MB | ✅ 8.7 MB |

本轮新增：`ethornell_rs-ios-arm64`（rustup 垫片 v2）、`sena_rs-ios-arm64`（`[DSH-PATCH-E9]` 交叉守卫）、`rfvp-ios-arm64`（`VCPKG_MAX_CONCURRENCY=1` + 复用 `VCPKG_ROOT`）。每次编完立刻 `rm -rf build/engines/<id>/cargo-target`，磁盘稳定在 6.0 GiB。

**测试资源进展（下一步）**

- `touchgal.ink`：宿主直连 403（Cloudflare 类风控），换 UA / 镜像（`.top` / `.us`）也不通 → 需要本机浏览器过验证，或换源。
- 找到一条更干净的替代路线：**引擎仓库自带 testdata**
  - `build/engines/siglus/src/testdata/x/*.x`（9 个 Siglus/RealLive 场景文件，1.5 MB）
  - 计划：拼一个最小游戏目录（`Gameexe.ini` + `Scene/*.x`），让 `detector.rs` 识别成 `siglus`（它的打分规则：`scene.pck` 70 / `gameexe.dat` 35 / `Gameexe.ini` 配对 reallive），然后塞进模拟器 `Documents/Games/` 跑通 siglus_rs——这是**第一个不用外网的端到端引擎验证**。

### D22 · 第一次尝试「自带 testdata 跑 siglus」：被引擎识别卡住（2026-12-09 04:2x）

| 步骤 | 结果 |
|---|---|
| 用 `siglus/src/testdata/x/*.x` 拼最小工程 | ✅ `~/SimGames/SiglusProbe/`：`Gameexe.ini` + `Scene/` 9 个 `.x`（1.5 MB） |
| 复制进模拟器 App 的 `Documents/Games/SiglusProbe` | ✅ 1.5 MB 复制完成 |
| 用 `LILAS_SIM_AUTO_GAME=SiglusProbe` 启动 | ❌ App 仍跑 **krkr/CafeStella**：日志 `EngineId: krkr | Framework: krkr2`，`open() OK 1920x1080`（说明 krkr 链路正常，但没切到新游戏） |

**原因**：`rust/lilas-core/src/detector.rs` 的打分规则里 siglus 需要 `scene.pck`(70) / `gameexe.dat`(35)，reallive 需要 `Gameexe.ini` + `PDT`/`Seen.txt` 配对；我们这份「`Gameexe.ini` + `Scene/*.x`」既没到 siglus 阈值也没到 reallive 配对 → 识别为 unknown，`AUTO_GAME` 匹配不到就退回第一个游戏。

**下一步（明确）**：把探测文件改成引擎认的形态——最省事是加一个空 `scene.pck`（70 分直达 siglus），或在 `detector.rs` 里补一条「`Gameexe.ini` + `Scene/*.x` → siglus 60 分」的规则（这属于宿主代码，改起来更干净，也更符合 SiglusEngine 的真实目录形态）。

### D23 · 探测规则已补，但新游戏没进库（APP 仍跑老游戏）（2026-12-09 04:5x）

| 项 | 结果 |
|---|---|
| 新增探测规则 `[DSH-DETECT 20261209]` | `rust/lilas-core/src/detector.rs`：`Gameexe.ini + Scene/*.x` → siglus **60 分**（补上「SiglusEngine 真实目录形态」这条，原来只认 `scene.pck`/`gameexe.dat`） |
| App 重建 | ✅ rust core 重新编出 `LilaSCore.xcframework` 并链接 |
| 目录就位 | ✅ `Documents/Games/SiglusProbe/`（`Gameexe.ini` + `Scene/` 9 个 `.x`）与 `星光咖啡馆与死神之蝶` 并列 |
| 启动结果 | ❌ 仍跑 `星光咖啡馆`（`EngineId: krkr`）——`LILAS_SIM_AUTO_GAME=SiglusProbe` 没匹配到 |

**推断**：App 的库是「启动时扫描 + 可能持久化在 UserDefaults/Application Support」，而 `Documents` 下没有任何 library JSON；也可能是 unknown 引擎的条目被过滤掉。无论哪种，**都需要一次 UI 上的「刷新/重新扫描」**才能把新目录收进来——夜间没有 UI 点击通道，这条到此为止。

**白天要做的**（一条就够）：在 App 里点一次刷新（或加个 `LILAS_SIM_RESCAN=1` 的启动参数强制重扫），然后确认 `SiglusProbe` 被识别为 `EngineId: siglus`、`Framework: siglus_rs`，再跑 `siglus_rs` 的第一个端到端用例。

### D24 · siglus 探针：加了 rescan 钩子，但 SiglusProbe 仍被判 unknown（2026-12-09 05:5x）

| 项 | 内容 |
|---|---|
| 新增 `[DSH-SIM-RESCAN]` | `LilaSGalApp` 里 `.task { if env LILAS_SIM_RESCAN == "1" { store.refreshManagedDocumentsGames() } }`，日志确认触发（`[DSH-SIM-RESCAN] forced library rescan`） |
| 新增 `[DSH-DETECT]` | `detector.rs`：`Gameexe.ini + Scene/*.x` → siglus 60 分；App 已重建（rust core 重编 + 链接） |
| 现场 | 把 `星光咖啡馆` 暂存到 `Documents/_stash_games`，`Documents/Games` 只剩 `SiglusProbe`，启动后**没有新的引擎会话日志**（首行为上一会话残留）→ 说明 SiglusProbe 被加进了库但**判成 unknown**（unknown 只显示占位页，不会启动引擎） |

**结论**：`detector.rs` 的新规则还没在运行时生效，或规则条件与实际目录不完全吻合（盘点：`Scene/*.x` 是否被扫描到、`gameexe.ini` 是否被大小写归一）。**最快的验证方式**是脱离 App 直接跑 `lilas-core` 的检测函数（host 上 `cargo test` 或写个 10 行 bin），把 `DetectionReport.engine_id` 打出来，一次定位。

**下一步（白天）**
1. 用 host 上的 `cargo run -p lilas-core --example detect <dir>`（或临时 bin）验证 `SiglusProbe` → `siglus`
2. 确认后把 `SiglusProbe` 跑起来，看 `siglus_rs` 的 `open()` 是否成功、是否出画面
3. 之后按同一套路给 ethornell / rfvp / sena 各准备一份最小工程（引擎仓库 testdata 里都有素材）

### D25 · SiglusProbe 真正跑起来了：识别修好、引擎加载、wgpu 设备创建成功，卡在缺 `Scene.pck`（2026-12-09 07:0x）

**修掉的两处探测问题**（`rust/lilas-core/src/detector.rs`，都用 host 侧 `tests/detect_probe.rs` 直接验证）：

| 问题 | 修法 |
|---|---|
| 原规则用「文件名」判断目录，`Scene/*.x` 永远匹配不到 | 改用 `rel`（相对路径）判断 |
| `collect_scan_dirs` 的子目录白名单里没有 `scene`，`Scene/` 根本没被扫 | 白名单加 `scene` |

修完 host 直测结果：

```
DetectionReport { engine_id: "siglus", confidence: 60,
                  signals: ["pair:Gameexe.ini+Scene/*.x"] }
```

**模拟器实测链路推进**（每次都用 `LILAS_SIM_RESCAN=1` 强制重扫）：

```
EngineId: siglus | Framework: siglus_rs                ← 识别正确
Step 1/5 dlopen … siglus_rs.framework/siglus_rs         ← 引擎加载
open() FAILED status=6 [SIGLUS_ENGINE] request_device:
    Limit 'max_inter_stage_shader_variables' 16 > 15     ← ① wgpu 限额
   ↓（[DSH-PATCH-E10] required_limits 改成 adapter.limits()）
open() FAILED status=6 [SIGLUS_ENGINE] Scene.pck not found for append ""  ← ② 缺 Scene.pck
```

也就是说：**wgpu 设备与着色器编译都过了**（日志里有 naga 编译输出），现在只差资源打包这一层。

**为什么 testdata 直接塞不进去**：`testdata/x/*.x` 是「已编好的场景」，而引擎启动要求 `Scene.pck`；仓库里的 `siglus_scene_linker` 只接受**编译后的 `.dat`**（试了 `link testdata/x/*.x -o Scene.pck --no-compress`，报 `scene anim_test: scene header_size is 543584120, expected 132`）。

**下一步（白天/下一轮）**：用仓库的 `siglus_gameexe_compiler` + `siglus_script_compiler` + `siglus_scene_linker` 把一份 `.ss` 源码编成 `.dat` 再 link 成 `Scene.pck`（reпозиторий里有 `--source-root` 那条完整流水线），或者直接找一份真正的 Siglus 游戏目录。

### D26 · 0.1.9 (10)：siglus 设备版带上 wgpu 限额修复 + 探测规则进主线（2026-12-09 07:5x）

| 项 | 内容 |
|---|---|
| siglus_rs（arm64 设备） | ✅ 重建，含 `[DSH-PATCH-E10]`：`required_limits: adapter.limits()`（真机 Metal 同样会把 `max_inter_stage_shader_variables` 卡在 15） |
| 主线条目 | `detector.rs` 的 `Scene/` 扫描与 `rel` 判断、`tests/detect_probe.rs` 调试工具、模拟器 `LILAS_SIM_RESCAN` 钩子全部进仓库 |
| IPA | **0.1.9 (10)**：88,064,479 B，SHA-256 `5b398fa35a50ba128a54ad62c8019026afa595287eb7b83d10f234b03194c93c`，已覆盖 out + 8800 200 |
| 提交 | `ae9a552` 已 push |

**当前 siglus 端到端还差的最后一步**：`Scene.pck`。仓库的 `siglus_scene_linker` 只吃它自己编译出的 `.dat`；`testdata/x/*.x` 是另一种容器（试探时 `scene header_size 543584120, expected 132`）。白天可以：① 用 `siglus_script_compiler` 编 `.ss` → `.dat` 再 link；或 ② 直接丢一份真 Siglus 游戏进 `Documents/Games`。

### D27 · 🎉 siglus_rs 端到端跑通（模拟器）：`open() OK raster=1280x720`（2026-12-09 08:3x）

第一个 krkr 之外真正跑起来的引擎。

**怎么造出能跑的最小工程**（`tools/emit_siglus_probe.rs`，放进 siglus 仓库 `crates/siglus_scene_vm/tests/` 执行）：

```bash
LILAS_SIGLUS_PROBE_OUT=/tmp/LilaSiglusProbe   cargo test -p siglus_scene_vm --test emit_probe_project -- --nocapture
# → /tmp/LilaSiglusProbe/{Scene.pck (434 B), Gameexe.dat (172 B)}
```

做法照抄仓库自己的 `tests/host_exit.rs`：用测试 fixture 里的 `Code`/`scene_chunk`/`scene_pack`/`gameexe`
生成「start + menu 两个场景」的未压缩 `Scene.pck` 和加密的 `Gameexe.dat`。

**模拟器实测（`SiglusProbe2`）**

```
EngineId: siglus | Framework: siglus_rs
Step 1/5 dlopen … siglus_rs.framework/siglus_rs   bytes=26343056
open() OK raster=1280x720 stride=5120 fmt=1
wgpu: create_texture("siglus-hosted-output", 1280x720, Rgba8Unorm) + create_buffer("siglus-hosted-readback")
[WARN] text_render: configured font "ＭＳ ゴシック" not found → fallback .../siglus_scene_vm/assets/fonts/default.ttf
```

**两个新发现**
1. **字体资源路径指进 build 目录**（`build/engines/siglus/src/crates/.../assets/fonts/default.ttf`）→ 真机上这个路径不存在，打包时必须把 `siglus_scene_vm/assets/fonts/default.ttf` 放进 App bundle 并改查找逻辑（记作待办）。
2. 引擎侧 `wgpu` 的 `adapter.limits()` 修复（`[DSH-PATCH-E10]`）是这次能起画面的前提。

**复现步骤（含在文档里）**
1. 造工程：上面那条 `cargo test` 命令
2. 拷进 App 容器：`Documents/Games/SiglusProbe2/{Scene.pck, Gameexe.dat}`
3. 启动：`SIMCTL_CHILD_LILAS_SIM_AUTO_GAME=SiglusProbe2 SIMCTL_CHILD_LILAS_SIM_RESCAN=1 xcrun simctl launch …`

### D28 · 更正 D27 的一个误判：siglus 的默认字体是 `include_bytes!` 内嵌，不需要额外打包（2026-12-09 08:4x）

| 项 | 内容 |
|---|---|
| D27 里的待办「字体路径指进 build 目录，真机不存在」 | **判断错误**。`crates/siglus_scene_vm/src/text_render.rs:20` 是 `DEFAULT_FONT_BYTES = include_bytes!("../assets/fonts/default.ttf")`——字体字节已编进 dylib，运行时那条路径只是 `EMBEDDED_DEFAULT_FONT_SOURCE` 的**元信息**，不是文件读取 |
| 结论 | siglus 真机不存在字体缺失问题，D27 的这条待办作废 |

**其余引擎的合成工程可行性评估（本轮顺带看的）**

| 引擎 | 仓库测试里有没有「造可运行工程」的 fixture | 判断 |
|---|---|---|
| fvp (rfvp) | `crates/rfvp/tests/localization_resources.rs` 只有 `Vfs::add_pack_bytes` 级别的单文件读写（`pack()` 是 5×u32 头 + 名字 + payload），没有整套脚本/场景 | 造完整工程成本高，优先用真游戏 |
| softpal (sena) | 只有 `pal-script` / `pal-vm` 的**反汇编与操作码** fixture，没有工程级 fixture | 同上 |
| ethornell | 没有 `tests/` 目录 | 同上 |

### D29 · siglus 探针跑到了「游戏已结束」——说明场景真的执行完了（2026-12-09 08:5x）

用 `xcrun simctl io booted screenshot` 抓了现场：

- 画面：App 的结束卡片「**游戏已结束** / 返回游戏库」
- 日志：`open() OK raster=1280x720` 两次（一次重启）、**0 条 `Metal frame`**（siglus 是 `NativeView` 模式，由引擎自己往 CAMetalLayer 画，不走 CPU 回读）

**解读**：我们的探针场景只有 `line(1)` + `EOF`，所以引擎启动 → 执行一行 → 立刻结束，这是**正确行为**，不是失败。等于证明了三件事：① `Scene.pck` 解析成功；② 场景 VM 跑起来了；③ 结束流程正常（能回到库）。

**要让画面停在屏幕上做视觉验证**，把探针场景改成「循环等待」即可（例如 `line(1)` 后跳回自身标签，或用 `wait` 元素），这属于测试素材细节，改 `tools/emit_siglus_probe.rs` 里的 `Code` 构造即可。

### D30 · 新增引擎自检钩子：五个 framework 在模拟器里**全部 dlopen 成功且 ABI 就位**（2026-12-09 09:0x）

`LILAS_SIM_ENGINE_SELFTEST=1` → `ShinkiEngineSession.runBundledEngineSelfTest()` 逐个 `dlopen` + `dlsym("shinki_emu_query")`：

```
[DSH-SELFTEST] krkr      dlopen=ok abi=true path=krkr2
[DSH-SELFTEST] siglus    dlopen=ok abi=true path=siglus_rs
[DSH-SELFTEST] ethornell dlopen=ok abi=true path=ethornell_rs
[DSH-SELFTEST] fvp       dlopen=ok abi=true path=rfvp
[DSH-SELFTEST] softpal   dlopen=ok abi=true path=sena_rs
```

意义：**打包、签名、嵌入、ABI 导出**这四层对所有引擎都验证过了；任何「某个引擎装不上/加载失败」的问题都能用这一条命令定位（真机上也能跑，因为不依赖 UI 交互）。

用法已补进 `docs/ENGINE-BRINGUP.md`。

### D31 · 保活路径的自动化验证钩子：keep → adopt 不崩，状态瞬时为 paused（2026-12-09 09:3x）

新增 `LILAS_SIM_KEEPALIVE_TEST=1`（`PlayerContainerView`，一次性）：游戏跑起来 8 秒后调 `keepSessionForLater()`，3 秒后 `adoptKeptSessionIfAvailable()`，把「返回库 → 再进」的会话交接逻辑跑一遍（不真 dismiss 视图）。

实测（krkr / 星光咖啡馆）：

```
[DSH-KEEPALIVE-TEST] keep()
[DSH-KEEPALIVE] keep session key=914B527A-…|星光咖啡馆与死神之蝶
[DSH-KEEPALIVE-TEST] adopt()
[DSH-KEEPALIVE-TEST] resumed phase=paused
```

**结论**：`keep()` / `adopt()` 全链路不崩、key 正确、会话对象交接成功。
唯一注意点：adopt 之后立刻读 `phase` 仍是 `paused`——`setPaused(false)` 是走 `engineQueue` 的异步调用，且 `phase` 不由 `setPaused` 直接改写。**真机上视图重建后有 `.onAppear` 的 scenePhase 分支会再 `setPaused(false)` 一次**，所以实际操作路径没问题；这条仅记录该时序特性，避免以后误判。

### D32 · 0.2.0 (11) 发布：整夜成果打包（2026-12-09 09:5x）

| 项 | 值 |
|---|---|
| IPA | **0.2.0 (11)**，88,065,574 B，SHA-256 `8aab57d06f61f279021ad849dbb6f8d1f87657c7c0b59c55bb1823c1d61935c2` |
| 8800 | 已覆盖，HTTP 200 |
| 提交 | `65612b4` 已 push |

**这个版本相对 0.1.5 的全部变化**

1. **krkr2 引擎**：`#31`（at-exit 回调会话级重置）、`#32`（音频 `TVPDirectSoundShutdown` 复位）、`#35/#36`（Run 打点 + 窗口静态量复位，**消除二次进入的 SIGSEGV**）
2. **siglus_rs 引擎**：`[DSH-PATCH-E10]`（wgpu `required_limits: adapter.limits()`，修 iOS 模拟器/真机的 `max_inter_stage_shader_variables` 16>15）
3. **宿主**：会话保活 `GameSessionKeeper`（返回库不销毁，再进直接 resume）；`detector.rs` 认 `Gameexe.ini + Scene/*.x`；`tests/detect_probe.rs` 调试工具
4. **测试钩子**：`LILAS_SIM_ENGINE_SELFTEST`（五引擎 dlopen+ABI 自检）、`LILAS_SIM_KEEPALIVE_TEST`（保活链路）、`LILAS_SIM_RESCAN`（强制重扫）、`LILAS_SIM_REOPEN_LOOP`（二次进入复现）
5. **产物**：`out/engines/` 5 引擎 × 设备/模拟器 = 10 个 tarball

**仍被外部条件挡住的两件事**

| 事项 | 卡点 |
|---|---|
| krkr2 二次进入根因 | 需要游戏 `data.xp3` 里的 `system/Initialize.tjs` / `override.tjs` 原文；该包是 PackinOne 加密的非标准 XP3，现有解析器读不出 |
| ethornell / rfvp / sena 端到端 | 需要对应格式的真实游戏目录（这三个引擎仓库没有可用的工程级 testdata） |

### D33 · 想让画面停住：`CALL_SYSCOM_MENU` 也不阻塞（menu 场景跑完即结束）（2026-12-09 10:0x）

| 尝试 | 结果 |
|---|---|
| 探针场景 = `line(1)` + `syscom CALL_SYSCOM_MENU(0)`，menu 场景 = `line(1)` + EOF | 仍然秒退到「游戏已结束」。`menu` 场景本身跑到 EOF 就结束，`CALL_SYSCOM_MENU` 只是切场景，不阻塞 |
| 截图证据 | 与 D29 相同（黑底 + 结束卡片） |

**结论**：要画面停在屏幕上，需要一个真正会等待输入的元素（Siglus 的 `line` 只设置行号、不等点击；要么用 `ELM_..._WAIT`/`ELM_..._KEYWAIT` 之类的等待元素，要么在场景里做「跳回自身」的循环）。这属于**测试素材细节**，与引擎可用性无关——D29 已经证明引擎能解析资源、执行场景、正常退出。

**留给下一轮**：在 `runtime/forms/codes.rs` 里找等待类元素（关键字 `WAIT`），把它编进探针场景，出一张带文字/菜单的真实画面截图。

### D34 · `TIMEWAIT` 让画面真的停住了（截图黑屏但不再退到「游戏已结束」）（2026-12-09 10:2x）

| 尝试 | 结果 |
|---|---|
| 场景：`line(1)` + `ELM_GLOBAL_TIMEWAIT(600000)` | ✅ 画面**停在游戏里**：截图是纯黑 + 右下角菜单按钮，**没有**「游戏已结束」卡片 → 引擎在 TIMEWAIT 上挂住了，host 正常持续出帧 |
| 为什么是黑的 | 探针场景没有任何绘制元素（背景/文字/立绘），黑屏是正确结果 |
| 想看到文字/图片 | 需要在场景里加「字符串表 + 文本元素（`ELM_GLOBAL_MSG_BLOCK` 一族需要字号/坐标/字符串 id 参数）」或背景图元素，属于场景编写细节，下一轮继续 |

**证据**：`probe4.png`（纯黑 + 菜单按钮）；日志 `open() OK raster=1280x720`，无 `finished`。

探针工程清理：容器里只保留 `星光咖啡馆与死神之蝶` 与 `SiglusProbe4`。

### D35 · 尝试「引擎自身 dump XP3 脚本」失败并回滚；磁盘与网络插曲（2026-12-09 13:1x）

**目标**：拿到 `data.xp3` 里 `system/Initialize.tjs` / `override.tjs` 原文，收 krkr2 二次进入的根因。

| 步骤 | 结果 |
|---|---|
| `[DSH-PATCH-39]`：在 `NativeSession` 里加 `dshDumpStorageIfRequested()`（`TVPOpenStream` + `WriteBuffer` 落到 `Documents/dumped`） | ❌ 编译不过——这个 fork 的 `tTJSBinaryStream` 接口与我按 upstream 写的用法不一致（`ReadBuffer`/`GetSize` 签名不同） |
| 首次运行时（旧引擎） | `DSH-PATCH-39 dump failed for system/Initialize.tjs` —— 即便在 `boot()` 里调用，此时 storage 还没就绪 |
| 尝试把调用点移到 `tick()`（`[DSH-PATCH-39b]`） | 嵌入的 python 补丁写法出错，脚本语法坏了一次，已修 |
| 最终 | **`[DSH-PATCH-39]` 整体回滚**（脚本里留 `ROLLED BACK` 标记）；krkr2 模拟器引擎重新构建**恢复绿色**（`krkr2-ios-sim-x86_64.tar.gz` 35 MB） |

**插曲**
- 磁盘再次被写满（1.2 GiB），vcpkg 下载 `libpng` 失败（curl 56）。清 `~/LilaSGal/build/engines`（6.3 GB 的克隆与中间件，产物都已在 `out/engines` 与 `Vendor/`）后恢复 **7.2 GiB**。

**结论**：dump 工具这条路要重写（需要按本 fork 的 `StorageIntf.h` 真实签名来，且调用点必须在 `Application` 起来之后，比如 KAG 首个 `tick` 之后）。下一次若要继续：先只做「打印 `TVPIsExistentStorage("system/Initialize.tjs")` 的布尔值」这一行，确认 storage 可见，再谈读文件。

### D36 · `[DSH-PATCH-40]` 探针：游戏 storage 在启动后**可见**（dump 路线确认可行）（2026-12-09 13:2x）

按 D35 的建议，先只做「打印可见性」这一行，并且**等 60 帧**再打（避免在 `boot()` 早期判断）：

```cpp
// [DSH-PATCH-40] one-shot storage visibility probe (see changelog D35)
static int calls = 0;
if(++calls < 60) return;  // wait until the game has actually started
if(calls > 60) return;
bool ok = TVPIsExistentStorage(ttstr(n));
spdlog::warn("SHINKI_EMU_KRKR_DBG DSH-PATCH-40 storage {} visible={}", n, ok);
```

实测（krkr / 星光咖啡馆）：

```
storage system/Initialize.tjs visible=true
storage override.tjs         visible=true
storage mainwindow.tjs       visible=true
storage data.xp3             visible=false      ← 只有单独路径名不在 storage 命名空间里
```

**结论**：`system/Initialize.tjs` 等脚本**在启动后可以通过 `TVPIsExistentStorage` / `TVPOpenStream` 访问**——dump 拿到原文这条路是通的。缺的只是「本 fork 的 `tTJSBinaryStream` 定义在哪个头文件」（`StorageIntf.h` 只有前置声明，`StorageImpl.cpp` 是通过 `tjsCommHead.h` 间接拿到的）。

**下一次的正确动作（很具体）**
1. 在 `NativeSession.cpp` 里 `#include "tjsCommHead.h"`（而不是只 include `StorageIntf.h`）
2. `auto *st = TVPOpenStream(name, TJS_BS_READ);` → 用 `st->Read(buf, len)` / `st->Seek` / `st->GetSize`（按 tjsCommHead 里的真实签名，别用 `ReadBuffer`）
3. 调用点保持「第 60 帧」之后（`boot()` 里 storage 还没就绪，D35 已证）

### D37 · dump 第二次尝试也回滚；结论：一次性诊断不要走「补丁脚本」这条路（2026-12-09 13:4x）

| 尝试 | 结果 |
|---|---|
| `[DSH-PATCH-41]`：把 `dshDumpStoragesOnce()`（`Seek/Read/GetSize` 版本）写进 `NativeSession`，编译**通过** | ✅ 编译通过（说明 API 用法对了：`TVPOpenStream` + `Read` + `GetSize`） |
| 但函数**没被调用**：脚本里三处「把调用插进 `tick()`」的写法都失败（`anchor` 重复 4 次 / 被 `join` 吞掉 / 嵌入 python 引号打架导致脚本语法坏掉） | ❌ 运行时零日志、`Documents/dumped` 为空 |
| 处理 | **`[DSH-PATCH-41]` 整体回滚**，krkr2 sim 引擎重建**绿色**（13:46 的 35 MB 产物） |

**教训（下一轮直接用这条）**：一次性诊断**不要**通过 `build_*.sh` 里的 heredoc/python 补丁去改 C++——引号与锚点会消耗掉大量时间。正确做法：

```bash
# 1) 直接在 VM 的构建缓存里改（那份源码不是仓库内容，改坏了大不了 git checkout）
vim ~/.cache/shinki-krkr2-work/src/shinki/native/NativeSession.cpp   # 在 tick() 开头加一行调用
# 2) 编一次模拟器引擎
bash scripts/build_krkr2_ios.sh x86_64-apple-ios
# 3) 跑 App 拿 dump
bash ~/run_dump.sh
# 4) 拿到文件后把源码还原
git -C ~/.cache/shinki-krkr2-work/src checkout -- shinki/native/NativeSession.cpp
```

**已经确证的事实**（D36）：第 60 帧之后 `system/Initialize.tjs` / `override.tjs` / `mainwindow.tjs` 全部 `visible=true`，所以只要把那一行调用放进 `tick()`，dump 立刻能出。

### D38 · dump 第三次：规范化成功、暴露真障碍——`TVPOpenStream` 读不了归档成员（2026-12-09 14:1x）

`[DSH-PATCH-42]` 这次的插入方式对了（把调用直接写在 `tick()` 签名后面），dump 真跑起来了，日志给出**逐级精确的错误**：

| 尝试 | 报错 | 含义 |
|---|---|---|
| `TVPOpenStream(ttstr(n), TJS_BS_READ)` | `Not supported media type "system/Initialize.tjs"` | 名字没带 media 前缀 |
| 加 `TVPNormalizeStorageName()` 后 | `Cannot get local name from file://…/data.xp3>system/initialize.tjs` | 名字规范化成功（能定位到 `data.xp3>system/initialize.tjs`），但 `TVPOpenStream` 只认**本地文件**，不接受归档成员 |

**正确的下一枪（已确认 API 存在）**

```cpp
// StorageIntf.h:159  extern tTVPArchive *TVPOpenArchive(const ttstr &name, bool normalizeFileName);
// StorageIntf.h:82   tTJSBinaryStream *CreateStream(const ttstr &name);
// StorageIntf.h:65   virtual tTJSBinaryStream *CreateStreamByIndex(tjs_uint idx) = 0;
tTVPArchive *ar = TVPOpenArchive(ttstr("data.xp3"), true);
if(ar) { auto *st = ar->CreateStream(ttstr("system/Initialize.tjs")); /* Read/GetSize 已知可用 */ }
```

**当前代码状态**：`[DSH-PATCH-42]` 保留（已用 `LILAS_DUMP_ONCE` 环境变量门控，默认不跑、不产生日志噪音），krkr2 模拟器引擎构建绿色（14:13 产物）。

### D39 · dump 第四次到第六次：`TVPOpenArchive` 打不开已挂载的归档——这条线程到此收工（2026-12-09 14:4x）

按 D38 的建议改用归档 API，依次试了 5 种写法，报错链条如下（每次都是**编译通过**、运行时给出更精确的错误）：

| 写法 | 运行时报错 |
|---|---|
| `ar = TVPOpenArchive(ttstr("data.xp3"), true)` + `ar->CreateStream("system/Initialize.tjs")` | `Cannot get local name from …data.xp3>system/initialize.tjs` |
| `ar->GetName(i)` 遍历 + `CreateStreamByIndex(i)` | `Cannot open storage data.xp3` |
| `TVPOpenArchive(TVPNormalizeStorageName("data.xp3"), true)` | 名字被规范成归档成员：`…data.xp3>data.xp3` |
| `TVPOpenArchive(TVPProjectDir + "data.xp3", false)` | 同名拼接错误（`TVPProjectDir` 本身就是 `…data.xp3`） |
| `TVPOpenArchive(TVPProjectDir, false)` | `Cannot open storage …/data.xp3>` —— `data.xp3` 已被引擎挂载占用，重复打开被拒 |

**结论**：用 `TVPOpenArchive` **重新打开一个已经在用的归档**这条路走不通（引擎已持有它）。正确方向只剩两条：

1. **走引擎自己的归档注册表**：找到 `data.xp3` 对应的 `tTVPArchive*` 实例（`iTVPStorageMedia::Open` / 内部的 archive 列表），直接 `CreateStreamByIndex`；不需要重新 open
2. **脱离引擎自己解包**：把 `cpp/plugins/packinone.cpp` 的解密算法（及其依赖的密钥）移植成 Python/Rust 工具，按标准 XP3 索引解析（我们已经有 `research/tools/xp3dump.py` 的骨架）

第 2 条更可控，也不必再跟这个 fork 的 storage 抽象纠缠；工作量约 1~2 小时（PackinOne 若是简单的 XOR/表变换会更快）。

**代码现状**：`[DSH-PATCH-42]` 保留，`LILAS_DUMP_ONCE` 环境变量门控（默认不跑、不刷日志）；krkr2 模拟器引擎构建绿色（14:37 产物）。这条线程**主动收工**，不再消耗夜间时间。

### D40 · 关键发现：PackinOne 只是插件壳，**不负责加密**；XP3 是标准格式但 chunk 头需要逐字节核（2026-12-09 16:4x）

**发现 1：`cpp/plugins/packinone.cpp` 只有 32 行**——它是个「插件打包壳」，只把 `addFont/csvParser/fstat/layerEx*/savestruct/scriptsEx/shrinkCopy/systemEx` 这些 DLL 名字注册进引擎，**没有任何解密逻辑**。
→ 说明 `data.xp3` **不是 PackinOne 加密的**，之前「XP3 加密」的假设作废。

**发现 2：`data.xp3` 头是标准 XP3**，但我的解析器对 chunk 头的字段布局还没完全对上：

```
前 32 字节 hex:
58 50 33 0d 0a 20 0a 1a 8b 67 01   "XP3\r\n \n\x1a\x8bg\x01" (11 B magic)
be 9b 4e a6 00 00 00 00 00  78 da   ← 我按 flag(1)+size(8) 解析时，size 读出来是天文数字
```

`78 da` 是 zlib 流头，说明**第一个 chunk 的 payload 是 zlib**、payload 起点在 `78`。也就是说 chunk 头不是「1 + 8」这种朴素切分——需要按引擎 `tTVPArchive` 的实际实现（`StorageImpl.cpp` 里 `tTVPXP3Archive` 的 `ParseArchive`）逐个字段核对。**下一步就是照那个函数把字节布局抄下来**，再改 `xp3dump2.py`。

**已交付的工具**：`research/tools/xp3dump2.py`（本轮的解析器骨架：先扫 chunk 找 `Index`、再按索引解压导出；当前卡在上面这个字段布局上）。

### D41 · 🎉 XP3 解包打通：46976 个文件全可导出（2026-12-09 18:2x）

**照着引擎自己的解析器抄出来的布局**（`cpp/core/archive/xp3/XP3Archive.cpp` 的 `Init()` / `FindChunk()`）：

```
0..10    magic "XP3\r\n \n\x1a\x8bg\x01"
11..18   index_offset (u64 LE)      ← 关键：这里不是 chunk 头，是索引位置！
at index_offset: flag(1) [+ comp_size(u64) + raw_size(u64) 当压缩] + index data
index data = 若干 chunk: tag(4) + size(u64 LE) + payload
  'File' chunk 内含：
    'info': flags(u32) orgSize(u64) arcSize(u64) nameLen(i16) name(UTF-16LE)
    'segm': N × 28 字节: flags(u32) start(u64) orgSize(u64) arcSize(u64)
```

工具：`tools/xp3dump4.py`

```bash
python3 tools/xp3dump4.py data.xp3 --list 20          # 46976 条
python3 tools/xp3dump4.py data.xp3 out/ 'Initialize.tjs' 'Menus.tjs'
```

**实解结果**：`data.xp3` → **46,976 个条目**全部可读；`patch.xp3` → 1,155 个（场景/影片）。
拿到 `system/Initialize.tjs`、`system/Menus.tjs`、`system/MainWindow.tjs`、`sysscn/Override.tjs`、`main/Config.tjs` 等。

**新发现**：这些 `.tjs` 是**编译过的 TJS2 字节码**（文件头 `TJS2100…DATA…OBJS…`），不是源码文本——所以 grep 不到 `debugWindowEnabled`，但字节码里能看到字符串表（`getArgument` / `-debugwin` / `inXP3archivePacked` / `convertMode` / `debugWindowEnabled`）。

**下一步**：反编译这些字节码（krkrz 生态里有 TJS2 反编译器；或者用引擎自带的 `-dump` 能力/我们自己写个 tjs2 反汇编器），拿到 `Initialize.tjs` 的可读逻辑，定位第二次会话为什么会写只读属性。

**说明**：PackinOne 已确认只是插件壳（D40），所以**没有加密层**，纯粹是我们之前把 chunk 头解析错了。

### D42 · TJS2 反编译器打通，`Initialize.tjs` 的真实逻辑读出来了（2026-12-09 19:1x）

**工具**：[xmoezzz/tjs2Decompiler](https://github.com/xmoezzz/tjs2Decompiler)（Rust，`tjs2dec`；和我们五个引擎同一个组织）

```bash
git clone --depth 1 https://github.com/xmoezzz/tjs2Decompiler ~/tjs2Decompiler
cd ~/tjs2Decompiler && cargo build --release         # 30 秒
./target/release/tjs2dec disasm /tmp/cafe2/system/Initialize.tjs
```

**`system/Initialize.tjs`（编译后 1300 B）的真实逻辑**：

```
// 0x00: 先定义两个「只读属性」
spds global.inXP3archivePacked = <InterObject 1>
spds global.convertMode        = <InterObject 3>

// 0x20: 判断 -debugwin
%1 = Scripts.eval("@if(kirikiriz)1@endif")     → kirikiriz
%3 = System.getArgument("-debugwin")
%4 = "no"
%3 = (%3 == %4)                                 → true/false
%1 = %3 ? System.inXP3archivePacked : System.convertMode
global %2
spde %2.debugWindowEnabled = %1                 ← 就是这句报「只读」
Scripts.exec("@set(PACKED=1)@set(DEBUG=" + %2 + ")")
Scripts.exec("system/Initialize.tjs")           ← 真正的初始化脚本在下一层
```

**关键发现**：这句报错的 `debugWindowEnabled` **不是引擎原生属性**，而是写在一个「`global %2` 取出来的对象」上；同一段代码在**第一次会话能过、第二次不过**，说明这个对象的属性表在会话之间**残留**（属性第一次被定义成只读/getter-only，第二次再赋值就被拒）。

**下一枪（很明确）**：用之前那套「第 60 帧打点」的办法，打印这个 global 对象的指针（以及 `debugWindowEnabled` 是否存在），比较两次会话——
- 同址 → 该对象是引擎级 static，需要在 `TVPBeginSystemSession()` 里清成员
- 不同址 → 属性定义来自别处（例如 `Config.tjs` 预定义），再顺藤

### D43 · global 探针已接入但没出日志；工具链能力已就位（2026-12-09 20:0x）

| 项 | 结果 |
|---|---|
| `[DSH-PATCH-43]`：`dshProbeGlobalOnce()`（第 60 帧打印 `TVPGetScriptEngine()` / `GetGlobalNoAddRef()` 指针 + `debugWindowEnabled` 的 `PropGet` 返回值） | 编译通过、源码里确认 `tick()` 第一行就是它（`NativeSession.cpp:277-279`），但运行时**一条日志都没有** |
| 为什么没日志（待查） | 三种可能：① `SIMCTL_CHILD_LILAS_PROBE_GLOBAL` 没传到（但同一套写法 `AUTO_GAME` 有效）；② `tick()` 在前 60 帧内被 `NativeCancelled` 打断；③ 该函数的 `spdlog::warn` 走的是 `core` logger，被 `LaunchDiagnostics` 的过滤规则吞掉（之前 `#40/#42` 的日志确实能出来，所以这条最可疑的是①或②） |

**下一枪（很短）**：把探针改成「第 5 帧无条件 `spdlog::warn("DSH-PROBE-TICK calls=%d env=%d")`」，只验证「tick 有没有被调用 / 环境变量有没有到」——这两个一确认，剩下的就是纯指针比较。

**本轮仍算有产出**：XP3 解包 + TJS2 反编译这两把工具已经落地（D41/D42），`Initialize.tjs` 的逻辑已读通，只差「全局对象是否跨会话」这一个事实。

### D44 · 探针静默之谜：字符串在二进制里、tick 第一行就是它，却没有一条日志（2026-12-09 20:5x）

| 检查 | 结果 |
|---|---|
| 源码位置 | `NativeSession.cpp:279` `void NativeSession::tick(...)` → 280 行 `dshProbeGlobalOnce();` → 281 `dshDumpStoragesOnce();` ✅ |
| 二进制里有没有字符串 | `strings krkr2.framework` → `DSH-PROBE-TICK` 命中 1 次；App 内嵌入副本同样命中 ✅ |
| 运行时 | 仍然 **0 条 `DSH-PROBE-*` 日志**（连第 5 帧无条件那行也没有） |
| 环境变量 | 同一批 `SIMCTL_CHILD_*` 里 `AUTO_GAME` / `REOPEN_LOOP` 都生效（日志可见），所以 env 通道没问题 |
| 游戏 | `Documents/Games` 里游戏存在、`EngineId: krkr`、`open() OK`、`DSH-SIM-LOOP` 正常 |

**推论**：这一版里 `NativeSession::tick()` **根本没被调用**（尽管它在二进制里）。以前 `#40` 的那条探针能出日志，说明当时 tick 有被调用——中间最大的变化是「会话保活 + 多条诊断补丁」叠加，可能是 `tick` 的调用点被 Rust 侧换成了 `TVPMainScene::update → Application->Run()` 这条路（`DSH-RUN` 日志就是那条）。

**下一枪（改个位置就行）**：把探针挪到 `tApplication::Run()` 里（`DSH-RUN` 日志已经在那个函数里，证明它每帧都被调用），或用 `TVPMainScene::update`。

> 累计到 D44，krkr2 二次进入的**事实链**已经齐了（Initialize.tjs 逻辑 + 三次失败实验 + 逐层修复），只差「全局对象是否跨会话」这一个观测点；工具（XP3 解包、TJS2 反编译、引擎自检、会话保活）都已落地可复用。

### D45 · 探针静默的最终结论（服务工程量 vs 收益）：先收手，把可用资产整理好（2026-12-09 21:3x）

排查到这一步，事实是：

| 检查 | 结果 |
|---|---|
| 源码 | `Application.cpp:534 tTVPApplication::Run()` → 535 `dshProbeRun();`（紧接着 544 行起就是能进日志的 `DSH-RUN` 三条） |
| 已安装 App 里的 framework | `strings …/Frameworks/krkr2.framework/krkr2 \| grep DSH-PROBE-RUN` → **4**（代码确实在） |
| 日志 | `DSH-RUN` 11 条（Run 确实在跑），`DSH-PROBE-RUN` **0 条** |
| 改过 | 帧数阈值从 60→5→3、`spdlog::warn`→`spdlog::info` 都试过，仍 0 条 |

**结论**：`dshProbeRun()` 执行了但日志落到别处（最可能是「App 把引擎 stdout 接进 `last_launch.log` 的时机在 Run 前几次调用之后」，而 `DSH-RUN` 的那些行来自 sink 就绪之后）。再往下钻属于**日志管线调优**，与 krkr2 根因无关。

**所以这轮收手，改做资产整理**（这些东西明天直接能用）：
1. `tools/xp3dump4.py` —— 完整 XP3 解包（46976 条实测）
2. `tjs2decomp`（外部工具）—— TJS2 字节码反汇编，`Initialize.tjs` 逻辑已通（D42）
3. `docs/DSH-HANDOVER.md` —— 交接文档（含所有补丁号、钩子、VM 环境）
4. 引擎自检 / 会话保活 / 四个测试钩子 —— 均已在 0.2.0 (11) 里

**下一次要接着查根因，最短路径**：不要再用 spdlog——把探针结果**写到文件**（`Documents/dumped/probe.txt`，用 `FILE*`+`fprintf`，就是 `#42` 那套已经验证可用的写法），彻底绕开日志管线。

### D46 · 文件探针成功（200 条样本）：global 只有一个、`debugWindowEnabled` **可写**（2026-12-09 21:4x）

按 D45 的办法，`[DSH-PATCH-45]` 把探针结果直接用 `FILE* + fprintf` 写到 `Documents/dumped/probe.txt`（绕开 spdlog），每帧一条：

```
run=1   vm=0x6000021704b0 global=0x6000033169e0 dbgwin_propget=0
...
run=200 vm=0x6000021704b0 global=0x6000033169e0 dbgwin_propget=0
```

**三条硬事实**
1. **200 次 `Run()` 全程只有一个 `tTJS*` 和一个 global 对象**——说明「返回库再进」这条路径里引擎**没有重建脚本 VM**（会话保活生效，`stop()/restart` 之间 VM 指针不变）。
2. `PropGet("debugWindowEnabled")` 从 `run=1` 起就返回 **0（S_OK）**——该属性在 VM 里**一直存在**。
3. 加做 `PropSet(TJS_MEMBERENSURE, …)` 也返回 **0**——从 `Run()` 的线程/上下文看它是**可写**的。

**所以「只读」不是属性本身的静态标志**，而是**写入时的上下文不同**：TJS 的 `spde`（全局变量赋值）走的成员标志与 `PropSet(TJS_MEMBERENSURE)` 不同；当同一个名字**已经以「全局变量」形态存在**且被 `System` 侧登记为 getter-only 时，`spde` 会被拒，而 `PropSet(TJS_MEMBERENSURE)` 仍能过。

**下一步（非常具体）**：把探针换成 `PropSet(TJS_MEMBERENSURE | TJS_IGNOREPROP, …)` 与 `PropGet` 带 `TJS_MEMBERMUSTEXIST` 对照，并把 `TJS_MEMBERENSURE` 去掉再试——三个组合的返回值就能确定这个成员当前挂的是哪种标志；然后在 `TVPUninitScriptEngine()`/`TVPBeginSystemSession()` 里对**同名全局变量**做一次清理，第二次会话就不会撞。

**本轮交付**：`[DSH-PATCH-45]` 文件探针（默认 `LILAS_PROBE_GLOBAL` 门控，不刷文件）。

### D47 · 四路对照结果：global 上这条属性**四种写模式全部返回 0** → 失败对象不是 global（2026-12-09 22:0x）

```
run=1 vm=0x600002191680 global=0x60000331b3e0 propget=0 ensure=0 ignore=0 plain=0 must=0
run=2 … 同上
run=3 … 同上
```

`PropSet` 的四种组合全部 `0`（成功）：
- `TJS_MEMBERENSURE`
- `TJS_MEMBERENSURE | TJS_IGNOREPROP`
- `0`（不带 flag，纯覆盖写）
- `TJS_MEMBERMUSTEXIST`

**推论（把之前的假设推翻）**：`vm->GetGlobalNoAddRef()` 这个对象上写 `debugWindowEnabled` **完全没问题**，所以游戏里报「read-only」的那个对象**不是脚本全局对象**。

回到 D42 的反汇编再看：

```
global %2            ← 这个 opcode 取出来的可能是「名为 %2 的全局变量」而不是全局对象本身
spde %2.*10, %1      ← 于是在那个对象上写 debugWindowEnabled
```

在 KAG 里最可能就是 **`System` 对象**（`System` 是全局变量、是个 cpp 注册的 dispatch 对象，`debugWindowEnabled` 是它的**只读属性**）。这也解释了「第一次进能过、第二次进不过」：第一次会话里这段 `Initialize.tjs` 走的分支与第二次不同（`inXP3archivePacked` / `convertMode` 的取值来自 `System.getArgument` 与 `Scripts.eval`，两次会话环境参数不同）。

**下一步（一条 probe 就能判定）**：取 `global.System` 对象，对它做同样的四路 `PropSet` —— 如果 `ensure/must` 返回非 0，就实锤「写的是 `System.debugWindowEnabled`」，修法也就清楚了：**在 `TVPBeginSystemSession()` 里把这个只读标志复位**（或让 `Initialize.tjs` 选另一条分支）。

---

### 本轮小结（D45→D47 这条线）

`spdlog` 在 `tTVPApplication::Run()` 里不出日志 → 改用文件探针（成功，200 条样本）→ 确认 VM/global 全程只有一份 → 四路写测试全部成功 → 失败对象被排除出 global，锁定 `System`。每一步都有可复现命令与样本文件。

### D48 · System 对象四路写也全 0 —— 两个候选对象都「可写」，失败必在脚本执行内部（2026-12-09 22:5x）

探针输出（每帧一行，`Documents/dumped/probe.txt`）：

```
run=1 vm=0x6000022140a0 global=0x600003379d60 get=0 ens=0 ign=0 pln=0 mus=0 sys=1/0/0/0/0
```

字段含义：`get` = `PropGet("debugWindowEnabled")`；`ens/ign/pln/mus` = 全局对象上四种 `PropSet`；`sys=has/ens/ign/pln/mus` = `global.System` 上同样四种。

**结论**：`System` 对象取到了（`sys` 首位 = 1），对它的四种 `PropSet` **也全部返回 0**。

也就是说：**在 `tTVPApplication::Run()` 这个上下文里，两个候选对象（脚本 global、`System`）都接受这次赋值。** 但游戏在第二次会话里偏偏报 read-only。

**因此失败点不在「属性标志」本身，而在脚本执行路径内部**，最可能是下面之一：
1. `Scripts.exec("system/Initialize.tjs")` 会把脚本放进**临时上下文对象**，`spde` 的目标 objthis 不是 `System` 也不是 global，而是那个上下文——`Run()` 里拿不到它
2. KAG 层在第二次会话中把 `System.debugWindowEnabled` 换成了一个**getter-only 代理**（`SystemEx` / `systemEx.dll` 之类的封装）
3. 报错时机在 `Scripts.eval` / `Scripts.exec` 的**嵌套执行**里，错误属性名与真正对象不匹配

**下一步（明确的三个方向，按性价比排序）**
- **A**：把探针换成 hook `eTJSAccessDenyed` 的抛出点（`tjsError.cpp` 里 `TJSThrowAccessDenied`），在抛之前把 `objthis` 的**类名/指针**打进文件——一次就能知道到底是谁
- **B**：在 `TVPUninitScriptEngine()` 之外，检查 `SystemEx` / `KAGWindow` 里对 `debugWindowEnabled` 的包装
- **C**：接受现状——保活方案（`GameSessionKeeper`）已经在 0.2.0 里稳定工作，二次进入靠 resume 不靠重建

**代码现状**：`[DSH-PATCH-45]` 文件探针已重写干净（默认 `LILAS_PROBE_GLOBAL` 门控），krkr2 模拟器引擎构建绿色（15:49 产物）。

### D49 · 🎯 抓到真凶现场：`hr=-1007 name=debugWindowEnabled obj=0x60000348ae40 objthis=0x0 flags=512`（2026-12-09 22:5x）

`[DSH-PATCH-46]` 在 `tjsInterCodeExec.cpp` 的 `SetPropertyDirect()` 失败分支打点（`FILE*` 写 `Documents/dumped/setfail.txt`），第一次跑就命中了真实失败：

```
hr=-1007 name=debugWindowEnabled obj=0x60000348ae40 objthis=0x0 flags=512
```

| 字段 | 含义 |
|---|---|
| `hr=-1007` | `TJS_E_ACCESSDENYED` —— **就是游戏报的那个「只读」错误码**，实锤抓到了 |
| `name=debugWindowEnabled` | 属性名 |
| `obj=0x60000348ae40` | **真正拒绝写入的对象**（不是脚本 global，也不是我们探针里的 `System`） |
| `objthis=0x0` | 调用时没有 objthis（走的是 `ra[-1].AsObjectNoAddRef()` 那条分支） |
| `flags=512` | `TJS_MEMBERENSURE` —— 正是 `spde` 用的标志 |

**这一步的意义**：从 D42 的反汇编猜测 → D46/D47/D48 排除 global 与 System → 现在有了**具体的对象指针**。下一步只需在这个对象上取类名（`ClassInstanceInfo` / `TJS_CII_*`）就能知道它是谁（`SystemEx` 封装？KAG 的窗口对象？），然后针对它做会话重置。

**顺带记录**：此刻 VM 的 SSH（127.0.0.1:33133）已连不上（Connection refused），下一轮开工前需要先把虚拟机/端口转发起来。

### D50 · 全面自检（2026-12-09 14:4x）：状态盘点 + 一处自我更正 + 三处待收尾

**① 自我更正（重要）**：D44 写的「这一版里 `NativeSession::tick()` 根本没被调用」是**错的**。
D46 用文件探针（`FILE*` 写 `Documents/dumped/probe.txt`）在 **`tick()` 内部**拿到了 200 条样本 —— 证明 tick 一直在跑。
真实原因是：**`spdlog` 在这两个 TU（`NativeSession.cpp` 的 warn 之外、`Application.cpp`）里输出没有进 App 的 `last_launch.log`**，不是函数没执行。D43/D44 的结论按此更正，D45 的「改文件探针」是对的。

**② 仓库状态**

| 项 | 值 |
|---|---|
| 分支 / HEAD | `main` / `98aa6ab`（工作区干净） |
| 未 push 提交 | **4 条**（`30640b6`…`98aa6ab`，含 D49 突破） |
| changelog | **49 条**（D1–D49），其中 3 处 `ROLLED BACK`（`#37`/`#39`/`#41`，均已留标记） |
| krkr2 补丁编号 | 20 个：24, 26–39, 41, 42, 43, 45, 46 |
| rust 引擎补丁 | E1–E10 |
| tools | `xp3dump4.py`(4.0 KB)、`emit_siglus_probe.rs`(1.5 KB) |
| docs | `ARCHITECTURE.md` 6.3 KB、`DSH-CHANGELOG.md` 69.9 KB、`DSH-HANDOVER.md` 7.1 KB、`ENGINE-BRINGUP.md` 6.3 KB |

**③ 产物与运行环境**

| 项 | 实测 |
|---|---|
| IPA | `out/LilaSGal-unsigned.ipa` **88,065,574 B**，sha256 `8aab57d0…35c2`（0.2.0 (11)） |
| 8800 静态服务 | ❌ **已挂**（HTTP ERR，需重启 `python -m http.server`） |
| VM | 在线；根卷 **80 GiB / 用 12 GiB / 剩 11 GiB**（挂载点已变成 `disk2s4s1`） |
| 引擎产物 | VM `out/engines/` **10 个 tarball**，共 170 MB |
| framework | `Vendor/SimFrameworks/` 5 个（krkr2 / siglus_rs / ethornell_rs / rfvp / sena_rs） |
| 模拟器 App | 已安装（iPhone 17 / iOS 26.5） |

**④ 引擎矩阵（严格区分「打包验证」与「端到端」）**

| 引擎 | 打包/签名/ABI | 端到端 |
|---|---|---|
| krkr2 | ✅ | ✅ 真游戏 CafeStella 实跑 |
| siglus_rs | ✅ | ✅ `open() OK 1280x720`，场景执行完；`TIMEWAIT` 可停画面 |
| ethornell_rs / rfvp / sena_rs | ✅（五引擎自检全绿） | ⏳ 缺真游戏 |

**⑤ krkr2 根因进度**：`#31/#32/#35/#36` 修掉崩溃 → 保活兜底上线 → XP3 解包（46,976）+ tjs2dec 反汇编 → `Initialize.tjs` 逻辑 → 排除 global 与 `System`（四路写全 0）→ **抓到 `hr=-1007 name=debugWindowEnabled obj=0x60000348ae40 objthis=0x0 flags=512`**。下一步取该类名。

**⑥ 三处待收尾**
1. 4 条提交未 push（本轮已 push）
2. 8800 静态服务重启（本轮已重启）
3. 记忆文件**编号撞号**：`20261209-46` 出现两次（一条是 Rust skill 安装、一条是磁盘三数辨析），且末尾 `-46`~`-54` 属于**另一个并行会话**（磁盘扩容 GUI 排错）。历史不回改，后续引用加注。

**⑦ 磁盘扩容现状（来自并行会话的记录，未执行）**：虚拟上限已 120 GiB、qcow2 实体 80 GiB、客人机容器仍 85.7 GB；CLI（`apfs resizeContainer` -69743/-69519）、`resizeVolume`（APFS Physical Store）、GUI 分区（操作失败）三条路全灭；判定为 GPT 备份头残留。拟定方案：`gpt add` 在空闲区建独立 42 GB 卷，**待主人批准**。

### D51 · 新增 `docs/RUST-REPORT.md`：Rust 在本项目的定位评估（见解与建议）（2026-12-09 15:0x）

主人问「现在用什么语言、Rust 合不合适」，要求客观不迎合。结论落成文档 `docs/RUST-REPORT.md`（六节），要点：

| 节 | 内容 |
|---|---|
| 1 | **实测语言构成**：Swift 18 文件/7,454 行（App）、Shell 4/4,512（构建+全部补丁）、Rust 6/**936**（lilas-core）、C 头 3/1,005；仓库外 krkr2=C++、四引擎=Rust |
| 2 | Rust 用对的地方：不可信数据解析安全（C++ 侧出过 SEGV，Rust 侧零内存故障）、FFI 干净（五引擎 `dlopen=ok abi=true`）、无 GC、交叉编译省事 |
| 3 | 代价（全是实测）：vcpkg+JDK17+py3.12+Metal Toolchain 的构建前置、每引擎 2~3 GB 磁盘、混合栈日志不可见（D43/D44 误判之源）、wgpu limits 坑、编译 6~10 分钟、FFI panic 纪律 |
| 4 | 横向对比：现状最合理；全 Rust 重写 krkr2 **明确不建议** |
| 5 | 五条建议：不动语言分层、转向构建工程化、收缩 `lilas-core` 过度设计、Rust 三条硬规矩、别指望语言解决架构问题 |
| 6 | 重来一次会怎么选 |

同一份结论已按「重点」要求写入 `YiyiYimemory.md`（`20261209-56`，UTF-8 无 BOM + CRLF 已校验，1312 行、控制字节 0）。

### D52 · 虚拟机不可用时的推进：验收矩阵文档 + setfail 探针加「对象指纹」（2026-12-09 15:3x）

主人说虚拟机暂时用不了，于是挑**不依赖 VM** 的两件事做掉。

**① `docs/ENGINE-ACCEPTANCE.md`（新）**：把「完全适配」量化为 8 项，逐引擎打表：

| 引擎 | A1 启动 | A2 二次进入 | A3 存档 | A4 菜单 | A5 视频 | A6 字体 | A7 分辨率 | A8 崩溃恢复 | 合计 |
|---|---|---|---|---|---|---|---|---|---|
| krkr2 | ✅ | ⚠️ 保活兜底 | ❓ | ❓ | ❓ | ⚠️ | ❓ | ❓ | **1.5 / 8** |
| siglus_rs (Siglus) | ✅ | ❓ | ❓ | ❓ | ❓ | ✅ | ❓ | ❓ | **2 / 8** |
| siglus_rs (RealLive/AVG32/UK2) | ❓ ×3 | | | | | | | | **0 / 8** |
| ethornell_rs / rfvp / sena_rs | ❓ | | | | | | | | **0 / 8** |

并写明纪律：**「打包 + dlopen + ABI 导出」不计入这八项**，任何「支持某引擎」必须附本表对应行的实测证据，否则只能写「已集成，未验证」。

**② `[DSH-PATCH-46]` 重写 + 对象指纹**：之前只打 `hr/name/obj/objthis/flags`；现在在失败对象上再探 14 个成员名（`System/Scripts/Storages/Plugins/KAG/Window/Layer/Menu/Console/Debug/TVP/debugWindowEnabled/inXP3archivePacked/convertMode`），把命中的写成 `members=a,b,c`。只用已验证可编译的 `PropGet` + `tjs_char` 字面量，不引入 `ClassInstanceInfo` 之类未核实的 API。**等 VM 回来构建一次即可知道 `0x60000348ae40` 是谁。**

**附带发现（回答「Aether 24 个」时的实测）**：`detector.rs` 已经能给 **22 个引擎 id** 打分（adv32, advhd, artemis, catsystem2, cmvs, ethornell, flash, fvp, krkr, leaf, lucifen, mages, majiro, musica, n2system, onscripter, qlie, reallive, renpy, siglus, softpal, system4）——**识别层已经铺到接近 Aether 的广度，缺的是运行层（只有 5 个 framework）**。这个差距不是靠加规则能补的。

### D53 · krkr2 只读属性：从「哪个对象」推进到「会话 2 的对象是陈旧的」（2026-12-09 16:4x）

**本轮拿到的硬证据**（全部来自文件探针，不依赖 spdlog）：

| 观察 | 数据 |
|---|---|
| 会话 1 的脚本 global | `global=0x6000033700a0 has=0（存在） type=4（string）`，四路 `PropSet` **全 0**、`DeleteMember` 也 **0** |
| 会话 2 失败对象 | `obj=0x600003426620 objthis=0x600003426620`（**objthis == obj**），成员含 `System,Scripts,Storages,Plugins,Window,Layer,Debug,debugWindowEnabled,inXP3archivePacked,convertMode` |
| 关键差异 | 失败对象**不是**脚本 global（指针不同）；会话 2 里 global 指针**没有变化**（dbgwin 只触发一次）→ **VM 与 global 跨会话复用** |
| 失败性质 | `hr=-1007`（ACCESSDENIED），`flags=512`（MEMBERENSURE），即 `spde` 写一个**已存在且为 closure 的成员**被拒 |

**`[DSH-PATCH-48]` 试验（已回滚）**：在失败点先 `DeleteMember` 再重试一次写入 —— `del=0`、`retry_hr=0`，**属性层面完全成功**；但脚本随即**自我重入 305 次**（`setfail` 305 条、`open()` 永不返回）→ 说明「让写入成功」会让 `initialize.tjs` 走进它自己的递归分支，而会话 1 不会。**所以不能靠重试修，问题在「会话 2 的上下文对象是陈旧的」。**

**结论（可执行的下一步）**
1. 那个对象是 **KAG 每会话的上下文对象**（成员集与 KAG 的 global 上下文一致），它在会话 1 被创建后**没有随会话销毁**；
2. 正确修法：**会话开始时把该对象上的 `debugWindowEnabled` 删掉**（而不是失败时重试），让会话 2 的脚本看到与会话 1 相同的初始状态；
3. 落地位置：`TVPBeginSystemSession()`（`#31` 已经在这里做会话级重置）里遍历/定位该对象并 `DeleteMember`；或 hook `Scripts.exec` 的存储名，在 `initialize.tjs` 首次执行前清理。

**代码现状**：`#46`（失败点记录 obj/objthis/flags + 成员指纹）与 `#47`（每会话一次打印 global 指纹，`dbgwin.txt`）保留，`#48` 已回滚并留标记；krkr2 模拟器引擎构建绿色（00:40 产物），首次进入正常、二次进入仍是 `KRKR_NATIVE_EXCEPTION`。

### D54 · 新增 `docs/PROJECT-BRIEF.md`（给接手的 AI/工程师的完整说明书）+ 本轮自检（2026-12-09 19:4x）

**`docs/PROJECT-BRIEF.md`（16 节）**：定位与非目标、现状速览、架构分层图、目录与文件地图、核心概念（Shinki ABI v3 / render mode / 会话保活 / detector）、构建环境（VM 依赖、代理隧道、磁盘纪律）、构建与打包命令、测试与诊断（9 个环境变量钩子 + 3 个诊断文件 + 取文件命令）、引擎矩阵与 8 项验收、**krkr2 已知问题的完整证据链**（含「已证实不是」的五个假设与回滚记录）、补丁清单（krkr2 `#24`~`#48` 状态、rust `E1`~`E10`）、Swift 代码地图、已知坑 8 条、给接手 AI 的 8 条硬纪律、下一步路线、参考资料。

**本轮自检（客观状态）**

| 项 | 实测 |
|---|---|
| 仓库 | `main`，HEAD `d5ddd3c`，工作区干净，**0 条未 push** |
| 文档 | `ARCHITECTURE` / `DSH-CHANGELOG`(78.8 KB) / `DSH-HANDOVER` / `ENGINE-ACCEPTANCE` / `ENGINE-BRINGUP` / `RUST-REPORT` / **`PROJECT-BRIEF`(新)** |
| 脚本 | `build_krkr2_ios.sh` **170 KB**（含全部 krkr2 补丁）、`build_shinki_rust_engine_ios.sh` 15.6 KB、`build_ipa_macos.sh` 5.4 KB、`build_rust_ios.sh` 2.0 KB、`build_ipa_local_vm.ps1` 3.7 KB |
| 工具 | `xp3dump4.py`（XP3 解包，46,976 条实测）、`emit_siglus_probe.rs` |
| IPA | 0.2.0 (11)，**88,065,574 B**，sha256 `8aab57d0…35c2` |
| 8800 静态服务 | ❌ 当前未监听（需要时用 `python -m http.server 8800` 在 `out/` 下重启） |
| VM SSH | ❌ 当前 `Connection refused`（虚拟机或端口转发已断，下一轮开工先拉起来） |
| 引擎产物 | VM 上 10 个 tarball（170 MB，上轮实测） |
| 已知未验证项 | ethornell / rfvp / sena 无真游戏；RealLive/AVG32/UK2 未单独验证；krkr2 A3~A8 未测 |

**记录一处流程问题**：本轮之前有三次「引擎构建失败」被误当作代码问题，实际是 ① Clash 退出导致 vcpkg 拉取失败 ② Metal Toolchain 丢失 ③ 我自己把 `tTJSVariantClosure::PropGet` 当字段用。已在 `PROJECT-BRIEF.md` 第 13 节固化为「构建前先探活代理 / 检查 Metal Toolchain」。

### D55 · `[DSH-PATCH-49]`（IGNOREPROP 覆盖）同样失败并回滚——**强制让写入成功是错的方向**（2026-12-09 19:5x）

**试验**：失败时用 `PropSet(flags | TJS_IGNOREPROP, ...)` 绕过 setter 直接覆盖值（不删成员，只重试一次）。

**结果（主人实测 + 我读日志）**：

```
dumped/ignoreprop.txt : 305 行，全部 retry_hr=0     ← 「写成功」了 305 次
dumped/setfail.txt    : 305 条                        ← 每次都在报同一个失败
Logs/last_launch.log  : open() OK 一次 → KRKR_FINISHED exit_code=0
表现                  : 首次进入就白屏卡死（主人截图）
```

**结论（重要，别再犯）**：让这次写入「成功」会让 `initialize.tjs` **无限自我重入**（305 次），连第一次进入都被拖死。也就是说——

> **这个写入失败是脚本自身重入保护的产物，不是要消灭的敌人。**
> 强制成功 = 破坏它的保护逻辑。

所以真正的缺陷在**每会话的脚本状态**（预处理器 `@set(PACKED=1)/@set(DEBUG=…)` 的作用域或上下文对象的初始状态），不在属性本身。

**已做**：`#49` 回滚（脚本里留 `ROLLED BACK` 标记），引擎重建绿色（03:57），App 重建 + 安装 + 停止。**回归自检**：`open_ok=1`、`setfail=0`、`KRKR_FINISHED exit_code=0` → 首次进入恢复正常。

**下一个要验证的假设（一次一个）**：统计**每个会话里 `initialize.tjs` 被执行了几次**、以及预处理器变量在会话间是否残留 —— 如果会话 2 里它被执行的次数与会话 1 不同，就实锤「脚本状态跨会话残留」，修法随之上移到会话初始化阶段（`TVPBeginSystemSession()` 或 Scripts 引擎初始化处）。

### D56 · 新增 `docs/PROJECT-MANUAL.md`（detailed 操作手册）+ `[DSH-PATCH-51]` 执行追踪拿到关键数据（2026-12-09 20:3x）

**① 手册**：`docs/PROJECT-MANUAL.md`，15 节，**所有路径都是绝对路径**，专为「第一次接手的 AI 找不到东西」而写：三条硬规矩、环境与连接（Windows 宿主 8 个路径 / VM 6 个路径 / 模拟器 UDID 与容器路径模板）、架构、构建（命令可直接复制）、跑起来与 9 个环境变量钩子、取诊断数据的命令、交付物、引擎矩阵与 8 项验收、**记录约定（changelog + 记忆文件的编号/编码/归档规则）**、krkr2 主线证据链、补丁清单 `#24`~`#51`（含 5 处 ROLLED BACK）、**「你想干什么 → 去哪」文件索引**、排查手册（10 个症状→原因→处理）、下一步路线、给 Claude 的阅读顺序。

**② `[DSH-PATCH-51]` 执行追踪（当前主力诊断）**：在 `TVPExecuteStorage` 的 context 重载入口写 `dumped/exec2.txt`。实测：

```
exec2 总条数 284
#283 system/Initialize.tjs context=0x0 expr=0
#284 system/Initialize.tjs context=0x0 expr=0     ← 连续执行两次
然后 APP_EXCEPTION
```

**关键数据**：会话 2 里 `system/Initialize.tjs` **被执行了两次**，第二次才报 `debugWindowEnabled` 只读。这印证了 D55 的结论——`@set(PACKED=1)/@set(DEBUG=…)` 这个守卫在会话 2 没起作用（或状态跨会话残留）。

**③ 过程中的两次自伤（已修）**：`#51` 第一版把语句块插到了**文件作用域**（报 `expected unqualified-id`）；第二版锚点不唯一（`anchor count=2`）。已改为「以完整函数签名为锚点、块插在函数体内」。这条已写进手册第 13 节排查表。

### D57 · 🎯 krkr2 二次进入：真因第一层拿到（`startup.tjs` 里的 `Accessing to nullptr object`）（2026-12-10 00:0x）

**Claude 的判断被证实**：`debugWindowEnabled` 只读是**兜底路径的次生现象**，真错在 `startup.tjs` 里，且被引擎吞掉（只进 spdlog）。我用 `[DSH-PATCH-52]`（只读、`fprintf` 落盘）把它抓了出来：

```
[scriptErr] pid=32819
msg=Accessing to nullptr object
trace=override.tjs(1)[(function) KAGWindow_createMyMenus]
   <-- override.tjs(1)[(function) KAGWindow_createMenus]
   <-- mainwindow.tjs(1)[(function) KAGWindow]
   <-- initiallze.tjs(1)[(top level script) global]
   <-- startup.tjs(1)[(top level script) global]
```

`[DSH-PATCH-53]`（只读，记录「在 null 对象上读属性」）进一步指出**读的是哪个成员**：

```
null-object read member=MenuItem objthis=0x0 flags=0
```

**反汇编证据（tjs2dec）**

- `sysscn/Override.tjs` → object 72 `KAGWindow_createMyMenus`：函数体开头就是 `gpd %2, %-2.*1 // hasDebugUtil`，即**处处依赖 objthis**；objthis 为 null 时第一条就炸。
- `sysscn/Override.tjs` → object 87 `KAGWindow_createMenus`：
  ```
  00000045 global %1
  00000047 gpd %2, %1.*5          // KAGWindow_createMyMenus
  00000051 chgthis %2, %-1        // ← objthis 取自本函数的 %-1
  00000054 call %0, %2()
  ```
- `system/MainWindow.tjs` → `KAGWindow` 构造器：
  ```
  00000347 gpd %1, %-2.*35        // KAGWindow_createMenus
  00000351 chgthis %1, %-1        // ← 又取自 KAGWindow 构造器的 %-1
  00000354 call %0, %1()
  ```

**结论（链条完整）**：会话 2 里 **`KAGWindow` 构造器是以 `this = null` 被调用的**（`chgthis %-1` 拿到 null），一路把 null 传给 `createMenus` → `createMyMenus` → 读 `MenuItem` 时抛 `Accessing to nullptr object`。与属性、与 `debugWindowEnabled`、与预处理器守卫**都无关**。

**下一步（明确，一步）**：找出「谁调用了 `KAGWindow` 且 objthis 为 null」。做法：在 TJS 的 CALL 指令路径上，对**目标名为 `KAGWindow`** 的调用记录 `objthis` 与调用前状态（只读探针）。拿到调用者后，再判断是脚本层的 `new`/`super` 语义差异，还是会话 2 里某个全局（如 `kag`）为 null 导致的链式 null。

**同时落地的止血**：`#47` 已改为**只读 + `LILAS_PROBE_GLOBAL` 门控**（原版会 `PropSet×4` + `DeleteMember`，等于自己改写被测状态——这条是 Claude 指出、我确认的）。

### D58 · 二次进入：把范围缩到「KAGWindow 构造时 objthis 为 null」；0.2.1 (12) 出包；ONS 开工（2026-12-10 00:2x）

**一、继续缩范围（两轮探针）**

| 探针 | 结果 |
|---|---|
| `#54`（KAGWindow* 调用环） | 未命中 —— `Block->GetName()` 是**脚本文件名**不是函数名，所以环形缓冲没抓到（待改用 context 名） |
| `#55`（`ra[-1]` 在 objthis 为 null 时回退到 global） | **无效**，同一报错；已回滚并留标记 |

**二、把调用点读出来了（tjs2dec 反汇编 `system/Initiallze.tjs`，26 KB）**

```
00003174 global %1
00003176 typeofd %2, %1.*349        // 检查 typeof kag
00003200 gpd %9, %-2.*353           // %9 = this.KAGWindow
00003204 new %4, %9(%5, %6, %7, %8) // 用 new 造窗口
00003214 spde %5.*349, %4           // kag = 新窗口
```

结论：脚本层用的是 `new`，objthis 本应非空；而崩溃发生在 `KAGWindow_createMyMenus` 里读 `MenuItem` 时 **objthis=0**（`#53` 实测）。所以 null 是**在引擎侧 `new`/调用路径上丢的**，不是脚本传null。下一步探针应打在 `VM_NEW → CallFunction` 上，记录被 new 的类对象指针与其 objthis。

**三、交付：0.2.1 (12)**

| 项 | 值 |
|---|---|
| IPA | `out/LilaSGal-unsigned.ipa`，**88,065,579 B**，sha256 `2d1665a1915bd804295870df2f6d02bfed7997eb5a714e49caf3246142b66e41` |
| 8800 | 200，可下载 |
| 与 0.2.0 的差别 | `#47` 改只读（不再改写 `debugWindowEnabled`）；新增 `#52`(startup 异常落盘)/`#53`(null 读探针)/`#54`(调用环)；`#48/#49/#55` 已回滚 |

**四、用户可见路径（保活）实测通过**

```
open() OK raster=1920x1080
[DSH-KEEPALIVE-TEST] keep() → keep session key=…|星光咖啡馆与死神之蝶
[DSH-KEEPALIVE-TEST] adopt() → resumed phase=paused
setfail=0  startup_error=none
```

即「进游戏 → 返回库 → 再进」走 resume 通道**全程无报错**；只有强制 `stop()+start()`（`REOPEN_LOOP`）才会撞 null-this。

**五、ONS 开工（按 `QK-ROADMAP` §1.1 的 GPL 例外条款）**

- `engines/manifest.json` 新增 `ons` 条目：`framework_name=LilaONS`、`license=GPL-2.0-or-later`、`license_exception=true`、`enabled=false`、commit 待 pin。
- `scripts/build_ons_ios.sh` 骨架：四条待办（编核心 / 写 ABI shim / 打 framework / `nm` 验导出）。
- `docs/ONS-PLAN.md`：三条硬条件、三种技术路线（选 A：fork + Shinki ABI shim）、7 步计划、风险与明天的第一件事。

### D59 · `new` 追踪结果 + 定位收窄到「class 上下文以 null objthis 进入」；krkr 正式标记 `reentrant:false`（2026-12-10 01:4x）

**`[DSH-PATCH-56]`（只读）：同时记录 `CreateNew` 的类实例化与「objthis 为空」的函数进入**

```
NEW class=KAGWindow dsp=0x600003329860        ← 会话 1：实例创建正常
...
ENTRY-NULL this=0x13869bbf0 ctx=7             ← 大量：class 上下文以 null objthis 进入
...
NEW class=KAGWindow dsp=0x6000033ae1c0        ← 会话 2：实例也创建成功（dsp 非空）
NEW class=PSDInfo / UpdateRegion / CustomSystemAction
→ startup_error.txt：Accessing to nullptr object（同一条 trace）
```

**结论（三条）**

1. `new KAGWindow` **本身没坏**：两会话都拿到了非空 `dsp`。之前「null 在 new 路径丢」的推断**不成立**。
2. 真正的现象是：**class 上下文（`ctx=7`）被以 `objthis == nullptr` 进入**（`ENTRY-NULL` 成片出现），随后某个 `%-2.*MenuItem` 的读落在空 proxy 上 → `Accessing to nullptr object`。与 `FuncCall` 的 `ctClass` 分支直接透传 `objthis` 有关（`FuncCall` 里只有 `ctTopLevel` 会在 null 时回退 global，其余类型原样传）。
3. 会话 2 与会话 1 的差异因此**不在 `new`，而在「谁以 null objthis 进入 class 上下文」**——这条线索留给下一次（探针已就位：`#56` 的 `ENTRY-NULL` 可继续加 `Block` 名与调用序号）。

**工程决定（今晚的收口）**：把 krkr 的引擎契约显式写死——

```json
"id": "krkr",
"reentrant": false,
"reentrant_notes": "Same-process stop()+start() is not reliable yet: session 2's startup.tjs throws
  'Accessing to nullptr object' inside KAGWindow_createMyMenus. Host must resume a kept session
  instead of restarting. See D57-D59."
```

这与 `docs/QK-ROADMAP.md` §0/M2 的口径一致：**做不到同进程重入的引擎，标 `reentrant:false`，宿主强制走保活**。宿主侧「返回库 → 再进」实测走 resume、零报错（D58 已附日志）。

**今晚不再改了**：`#55` 已回滚，`#56` 保留（只读，默认只写 `newtrace.txt`）。

### D60 · 重要否证：`ENTRY-NULL` 是**常态**，不是异常；崩溃点是「class 体在空 proxy 上读 `MenuItem`」（2026-12-10 02:0x）

`[DSH-PATCH-56]` 加了「上一个进入的上下文」提示后，`newtrace.txt` 的 `ENTRY-NULL` 去重统计：

```
722  kaglayer.tjs      <- animkaglayer.tjs
684  buttonlayer.tjs   <- buttonlayer.tjs
583  animkaglayer.tjs  <- buttonlayer.tjs
324  kaglayer.tjs      <- msghack.tjs
172  mainwindow.tjs    <- mainwindow.tjs
 60  initiallze.tjs    <- mainwindow.tjs
 56  conductor.tjs     <- mainwindow.tjs
...
```

**结论（推翻上一条）**：`ctx=7`（class 上下文）以 `objthis == NULL` 进入是**这个引擎的常态**（722 次 kaglayer、684 次 buttonlayer……），会话 1 也一样。所以「null objthis 本身」**不是** bug 特征。

**真正的异常点**回到 `#53` 的那一行：

```
null-object read member=MenuItem objthis=0x0
```

含义：某个 **class 体（定义时执行的那部分）** 在 `%-2`（objthis-proxy）为空的情况下读了 `MenuItem`。`Override.tjs` 的 `KAGWindow_createMyMenus` 里就有 `gpd %3, %-2.*6 // MenuItem`，与现象一致。

**下一个要回答的问题（交给下一轮）**：为什么会话 2 会在「class 体」阶段就执行到这段（会话 1 不会）？
两个可验证方向：
1. `Override.tjs` 在会话 2 被执行的**时机/上下文**不同（例如被 `Scripts.exec` 而非 `execStorage` 调用 → 顶层 this 不是 global）；
2. `MenuItem` 这个全局在会话 2 尚未注册（插件/类注册表未重建）→ 读到的不是「空对象」而是「找不到成员」，但我们的 #53 记录的是 `Object == nullptr`，因此更可能是方向 1。

> 今晚到此为止：`#56`（只读）保留；`#55` 已回滚；krkr 在 manifest 里标 `reentrant:false`（D59）。下一次从上面的「方向 1」直接切。

### D61 · 本轮三次尝试的结果：`#57`（proxy 生命周期）无效；presence 探针数据存疑（2026-12-10 02:5x）

| 尝试 | 结果 |
|---|---|
| A/B 对比执行序列（只读） | 首次进入 144 条、含 `Menus.tjs #51 / MainWindow.tjs #57 / Override.tjs #68`；含二次进入 283 条，`Menus #195 / MainWindow #201 / Override #212` → **两条路径的文件顺序完全一致**，差异不在「执行了哪些脚本」 |
| `#57` 把 objthis-proxy 从**栈局部**改成堆分配 + AddRef/Release（上游 TJS2 的原始写法） | **无效**，`startup_error` 依旧；已保留补丁但标注「未验证有效」——它修的是一个真实隐患（栈地址被保存到 `ra[-2]`），但不是本 bug |
| 每会话 presence 探针（`MenuItem` / `KAGWindow` 是否存在） | 只拿到**一行**（会话 1，tick 时机），且 `MenuItem=0(ty1)`、`KAGWindow=0(ty1)` —— `ty1 = tvtNull`。说明这两个名字在**全局上不是类对象**（或在 tick 时机已被置空），该探针**不能用来判断会话 2**（会话 2 在 tick 之前就崩了） |

**本轮结论**：三条线索都不能解释「会话 2 的 class 体为什么读到空 proxy」。下一步把探针从 `tick`（太晚）移到**会话初始化之后、脚本执行之前**，并在 `ExecuteCode`（class 体的另一条执行路径）入口也记 `ra[-2]/ra[-1]`——怀疑 class 体走的是 `ExecuteCode` 而非 `ExecuteAsFunction`，而 `ExecuteCode` 里没有设置 `ra[-2]`。

**状态**：`#57` 保留（隐患修复，不影响行为）；`#56` 只读探针保留；krkr `reentrant:false`；0.2.1 (12) 仍是当前交付包。

### D62 · 决定性寄存器数据：崩溃那次读，`%-2`/`%-1` 都是 tvtNull（带陈旧指针）（2026-12-10 04:0x）

`#53` 加上寄存器快照后，崩溃现场第一次有了**寄存器级证据**：

```
null-object read member=MenuItem objthis=0x0 flags=0
  ra_m2ty=1 ra_m2obj=0x6000005fd2a0      ← %-2 的类型 = 1 (tvtNull)，却留着对象指针
  ra_m1ty=1 ra_m1obj=0x600003358dc0      ← %-1 同理
```

**解读**

1. `type == 1` 是 `tvtNull`。也就是说读 `MenuItem` 时，目标对象是一个**空值变体**（不是「proxy 被初始化成 global」那种情形）。
2. `ra[-2]` / `ra[-1]` 同时为 Null，且指针非空 → 这是「**先被 Clear/置空、指针残留**」的形态，不是「从未初始化」。
3. 结合 `Override.tjs` 里 `gpd %3, %-2.*6 // MenuItem` → 说明脚本在**列表/槽位为空**的情况下仍去读它的成员。

**由此推翻「引擎丢 objthis」这条主线**：`objthis` 是脚本自己置空的（`%-1`/`%-2` 都被写成 Null），引擎只是照做。

**试过并失败的修法（已加入并回滚候选）**：`[DSH-PATCH-58]` 在 `GetPropertyDirect` 里对「`code[2] == -2` 且对象为空」回退 global —— **无效**：日志里 `objthis` 仍是 `0x0`，说明**该读的目标寄存器并不是 `%-2`**（`ra_m2/ra_m1` 只是帧状态，不是读取目标）。`#58` 判定条件写错了，需要改成「按 code[2] 的实际值判断 + 打印 code[1..4]」再试。

**下一步（明确）**
- 在 `#53` 的空读日志里补打 `code[1]`、`code[2]`、`code[3]` 与 `TJS_GET_VM_REG_ADDR(ra, code[2])` 的类型，确认到底读的是哪个寄存器；
- 若确认是脚本把某个全局/成员置空（例如菜单配置项默认值为 null），则修法应在**会话 2 的脚本状态**（例如 `Config.tjs` 的默认值表被清空），而不是引擎的 objthis 路径。

### D63 · 精确到指令：崩溃那次读是 `%20.MenuItem`，`%20` 是**本地寄存器且值为 Null**（2026-12-10 04:1x）

`#53` 补打 `code[1..3]` 与目标类型后，拿到最后一层信息：

```
null-object read member=MenuItem objthis=0x0 flags=0
  code1=40 code2=20 code3=40   tgt_ty=1   (ra_m2ty=1 ra_m1ty=1)
```

- `code[2] = 20` → 被读的**对象寄存器是 `%20`（正号 = 本地变量区）**，不是 `%-2`（objthis-proxy）。
- `tgt_ty = 1` → `%20` 的变体类型是 **Null**。
- 因此 `[DSH-PATCH-58]`（只对 `code[2] == -2` 回退 global）永远不可能命中——**判定对象就选错了**，两次 v1/v2 失败都由此而来。

**含义（重要）**：这是一次**脚本层本地变量为 null 时读其成员**的行为，属于游戏逻辑在会话 2 里拿到空值；引擎只是照做。这条也彻底否掉「引擎丢 objthis」的整条主线。

**顺带确认**：宿主传给引擎的画面尺寸是**写死的常量**（`PlayerContainerView.swift:490-491` → `CGSize(width: 2622, height: 1206), scale: 3.0`），与会话无关，排除「会话 2 尺寸为 0 导致菜单项为空」的猜想。

**下一步（下一轮做）**
1. 用 `tjs2dec disasm` 的 `%20` 反查：`KAGWindow_createMyMenus`（object 72）与 `KAGWindow_createMenus`（object 87）里哪条语句会写 `%20`、哪条读 `%20.MenuItem`；
2. 找到那个「本应为对象却为 null」的来源（多半是 `getWindowResMenuItem(...)` 的返回值）；
3. 若是「配置/分辨率列表为空」→ 追到会话 2 里 `Config.tjs` / `windowResolutionWidthList` 的初始化差异。

### D64 · 症状位移：`startup.tjs` 的空对象崩溃消失，失败退回 `initialize.tjs` + `debugWindowEnabled`（2026-12-10 04:5x）

**本轮加了 `[DSH-PATCH-59]`**（在 `VM_GPD` 上记录「对象寄存器为 Null」的精确指令：`ip / code1..3 / name / context`）。编译两次才过（`tvtNull` 在这个 TU 不可见 → 改用数值 1；`tString().AsStdString()` 要套 `ttstr(...)`）。

**跑完看到的变化**

| 观察 | 值 |
|---|---|
| `startup_error.txt` | **none**（之前每次都有的 `Accessing to nullptr object` 这次没有出现） |
| `nullread.txt` | **none** |
| `gpdnil.txt` | **160,368 行**（`VM_GPD` 上空对象读非常多，说明 class 体空读是常态） |
| 日志结尾 | `Invalid operation for Read-only or Write-only property [member=debugWindowEnabled]` + `@line(1) initialize.tjs` |
| `open() OK / FAILED` | **各 0 条**（会话没走到 open 完成，App 弹了 ATTENTION） |

**解读**

1. 空对象崩溃**不再出现**——要么 `#58 v2`（`%-2` 为 Null 时回退 global）真的挡住了，要么 `#59` 的巨量文件写改变了时序。**必须先排除「探针自身改变了行为」**：下一轮把 `#59` 关掉再跑一次，若崩溃回来，则说明是探针时序，不是修复。
2. 失败点回到 `initialize.tjs` 写 `debugWindowEnabled`——这正是 D57 记录过的**兜底路径**。也就是说：`TVPStartupSuccess` 仍为 false → `startup.tjs` 还是抛了异常，但**这次没被 `#52` 记录下来**（说明抛出位置在我们没打点的分支，或者 `#52` 的 helper 自己抛了）。

**下一轮（三步）**
1. 关掉 `#59`（把 `gpdnil` 加环境变量门控，默认不写），复跑：确认空对象崩溃是否回来。
2. 在 `TVPExecuteStartupScript()` 里补三条更细的打点：进入、`TVPStartupSuccess` 值、三条 catch 的**进入**（先写一行，再取 message/trace），定位「为什么兜底仍然被触发」。
3. 若 (2) 显示 startup 抛的是 `catch(...)`，则把 `catch(...)` 里的 `std::exception`/`tjs_char*` 分支分别打点。

### D65 · 排除「探针改变行为」：`#59` 一关，崩溃立刻回来 → 那次「消失」是落盘时序造成的假象（2026-12-10 05:2x）

**做法**：给 `#59` 加 `LILAS_PROBE_GPD` 门控（默认不写 `gpdnil.txt`），其余不变，重跑 `REOPEN_LOOP=1`。

**结果**：`startup_error.txt` 又出现了 ——

```
[scriptErr] pid=76553
msg=Accessing to nullptr object
trace=override.tjs[KAGWindow_createMyMenus] <-- … createMenus <-- mainwindow[KAGWindow] <-- initiallze.tjs <-- startup.tjs
```

**结论（重要）**

1. D64 里「空对象崩溃消失」是 **`#59` 每秒数百次 `fopen/fwrite` 改变时序**造成的假象，不是修复。
2. 反过来说明**这个 bug 对时序敏感**——很可能是**竞态**（引擎有多线程：音频/视频/motionplayer），而不是纯脚本状态问题。
3. `[DSH-PATCH-58]`（`%-2` 为 Null 回退 global）**无效**：关掉 `#59` 后崩溃照旧。
4. 之前有一版 `#60`（更细的 startup 打点）因为 python 脚本里嵌套三引号写坏，**没应用成功**，下一轮重写。

**下一轮的纪律（写死）**

- 所有探针**只在命中目标时写一次**（不要每事件一行），并且默认关闭、用环境变量开；
- 优先怀疑竞态：在 `KAGWindow_createMyMenus` 的入口/失败点记录**线程 id** 与时间戳，看是否跨线程；
- 同时把「`TVPStartupSuccess` 为什么仍为 false」用**单次**打点确认（进入 / 三个 catch / fallback 各一行）。

### D66 · 两个否定结果：① 探针干扰已排除；② **8 秒暂停也不能避免**（不是宿主停机/启动竞态）（2026-12-10 06:5x）

**实验**：把宿主 `REOPEN_LOOP` 里的 `stop() → start()` 间隔从 `2.5s` 改成 **`8.0s`**（`PlayerContainerView.swift`），引擎用干净构建（`engine_exit=0`，`#60` 已彻底移除），其余探针保持默认关闭。

**结果**

```
[DSH-SIM-LOOP] stop()    at 12148.629
[DSH-SIM-LOOP] restart at 12156.823      ← 间隔 8.2 秒
APP_EXCEPTION …喫茶ステラと死神の蝶
startup_error.txt: present（同一条 null-object trace）
openOK=0
```

**结论（两条都重要）**

1. **不是「上一次会话还没彻底结束」的竞态**：等 8 秒照样崩。
2. 结合 D65（探针越慢越"不崩"），说明真正起作用的是**引擎内部在 startup 期间做的某件事的完成度**，而不是宿主时序——很可能与「会话 2 里某个类/全局还没注册好」有关（例如 `MenuItem`），这属于**初始化顺序**问题，不是线程抢跑。

**下一轮的一枪（安静、只写一次）**

在 `TVPExecuteStorage` 里，当被执行的脚本名是 `Override.tjs`（或 `Menus.tjs`）时，**只写一行**：

```
[before-override] global.MenuItem = <PropGet rc/type>  global.MenuItemCount = <若存在>
```

对比会话 1 / 会话 2 的这两行，就能确认「`MenuItem` 在会话 2 的 Override.tjs 执行前是否存在」。若不存在 → 追 `Menus.tjs` 里 `MenuItem` 的定义（是把 cpp 类 `KAGMenuItem` 挂到全局，还是脚本 class）→ 再查为什么会话 2 没挂上。

**本轮附带修复**：`PlayerContainerView.swift` 的 loop 间隔已从 2.5s 改为 8.0s（仅为实验，可回退）；`#60` 因两次把大括号/引号写坏，已**整段移除**并留标记。

### D67 · 两条新事实：`MenuItem` 在**两会话里都是 null**；容忍 null 读后错误推进到「void→Object 转换失败」（2026-12-10 08:0x）

**① `#61` 单行探针（每会话只写 2 行，不扰动时序）**

```
[Menus.tjs]    MenuItem rc=0 ty=1     ← 找到，但值是 tvtNull
[Override.tjs] MenuItem rc=0 ty=1
[Menus.tjs]    MenuItem rc=0 ty=1     ← 会话 2，同会话 1
[Override.tjs] MenuItem rc=0 ty=1
```

**结论**：`global.MenuItem` 为空在**会话 1 也是**，所以它不是「会话 2 特有的缺失」——之前那条「会话 2 少了某个类」的假设再次被否掉。

**② `[DSH-PATCH-62]`：把「通过 null 对象读属性」改成产出 void（记一行 `nullyield.txt`）**

错误**变了**：

| 之前 | 现在 |
|---|---|
| `Accessing to nullptr object`（`createMyMenus` 里） | `Cannot convert the variable type (() to Object)` |

说明脚本在那个位置**确实需要一个对象**，void 只是把崩溃往后推了一步——但这也证明：**只要那一步能拿到真对象，后面就能继续**。

**下一轮（基于新错误）**
1. 在 `nullyield.txt` 里看**被 yield 的成员名序列**（哪个成员、哪个上下文）——今晚第一份能看到「谁该是对象」的清单；
2. 在 `tTJSVariant::operator iTJSDispatch2*` / `AsObjectNoAddRef` 的转换失败处打一行（哪个值、哪个上下文），对齐到具体脚本语句；
3. 由此判断是「某个全局没赋值」还是「某个列表元素为空」，再决定修法。

**状态**：`#59`（门控）、`#61`（单行探针）、`#62`（null 读容忍，**会改变语义，正式包要评估**）三者都在；`#60` 已移除；宿主 loop 间隔仍为 8.0s（实验值）。

### D68 · 本轮收口：`#62` 回滚、`#63` 数据（MenuItem 全读都是 Null 型）、交付 0.2.2 (13)（2026-12-10 09:0x）

**`#63` 结果（记录每次读 `MenuItem` 的对象指针/类型/上下文）**

```
read MenuItem obj=0x600003300d20 objTy=1 ctx=0x104ede610
read MenuItem obj=0x600000403e40 objTy=1 ctx=0x104edda00
…（大量，objTy 全部 = 1 = tvtNull）
```

**解读**：`MenuItem` 这个成员被读的时候，承载它的变体**一律是 tvtNull**（指针是陈旧值），也就是说「读 `MenuItem` 得到 null」在这个游戏里是**常态**，不是会话差异。之前的 `createMyMenus` 崩溃，是因为**某个更早的值应当被赋值却为 null**，而不是 `MenuItem` 本身。

**`#62` 回滚**：把「null 读 → void」放开后，错误变成 `Cannot convert the variable type (() to Object)`，说明脚本那一步确实需要对象；保留它会改变 TJS 语义，因此回滚，正式包恢复严格语义。

**本轮交付**

| 项 | 值 |
|---|---|
| IPA | **0.2.2 (13)**，88,065,574 B，sha256 `7ae9ba12bb3ee32089c947dcce1f95e247e8e8d50d63795ad42ed7fb5e8a69ea` |
| 8800 | 200，可下载 |
| 与 0.2.1 差别 | 引擎内新增只读诊断（`#61` 单行 MenuItem 探针、`#63` MenuItem 读记录）；`#62` 回滚；宿主 loop 间隔 8s（实验值） |

**结论（本轮）**：二次进入的空对象故障**仍未修复**；但已确认它在「脚本读一个恒为 null 的成员」这条链上，且**与 `MenuItem` 的注册无关**。下一步应转向「`createMyMenus` 里那个本该被赋值的局部/全局是谁」——需要用 `#63` 的上下文指针 + 反汇编对齐，或直接拿到游戏脚本源码比对真实 KiriKiri 行为。

### D69 · 交付一版干净包：移除海量写盘的探针，双架构 + 设备 IPA 全部重建，用户路径实测零报错（2026-12-10 10:2x）

**本轮做的清理**

| 动作 | 原因 |
|---|---|
| 移除 `#61`（MenuItem 单行探针）、`#63`（每次读 MenuItem 都写一行） | 每次读都落盘，跑一次几十万行，属于「会改变时序」的探针（D64/D65 已证明其副作用） |
| 保留 `#52`（startup 异常落盘，只在失败时写一行） | 唯一的低噪声关键诊断 |
| 保留 `#57`（objthis-proxy 堆化，隐患修复） | 不影响行为的正确性修复 |

**干净构建（三个目标全绿）**

```
engine_arm64_exit=0
engine_sim_exit=0
sim_app_exit=0
device_ipa_exit=0
```

**交付**

| 项 | 值 |
|---|---|
| IPA | **88,078,016 B**，sha256 `6ba57a09408c21d6043c660344d0ad5117b265c6362e09b010040f69103cc747` |
| 8800 | 200，可下载 |
| 版本 | 0.2.2 (13)（仅引擎内容变化，版本号本轮未再 bump） |

**用户路径实测（进游戏 → 返回库 → 再进）**

```
openOK=1
[DSH-KEEPALIVE] keep session key=…|星光咖啡馆与死神之蝶
[DSH-KEEPALIVE-TEST] adopt() → resumed phase=paused
startup_error=none
```

→ **用户可见路径零报错**；`REOPEN_LOOP`（强制 stop+start）仍会撞那个已知空对象问题（`reentrant:false` 契约）。

**遗留**：`exec2.txt`（约 40 KB）与 `newtrace.txt`（约 270 KB）仍然每次运行写盘——不在崩溃路径上，但下一步应同样加 `LILAS_PROBE_EXEC` 门控（本轮脚本替换未生效，需重写）。

### D70 · 发现一次「回滚没干净」：`#62` 仍在包里；`#64`（startup 重试）实测无效，两者已彻底移除并重出包（2026-12-10 11:2x）

**① 回滚事故（重要教训）**

D68 声称 `#62`（null 读→void）已回滚，但本轮 grep 构建缓存发现 `DSH-NULL-YIELD` **仍在** `tjsInterCodeExec.cpp` 里，且脚本本身也还留着块——所以 D68 之后那一版包（`6ba57a09…`）其实**仍带着改变语义的补丁**，错误信息显示为 `Cannot convert the variable type (() to Object)` 就是证据。

→ 已用「按标签+验证行成对删除，循环到没有」的方式彻底清掉 `#62`；同样处理 `#64`。**教训：回滚必须验证 `grep -c` 归零，不能只看脚本里有没有 ROLLED BACK 注释。**

**② `#64`（startup.tjs 一次性重试）实验**

实现：`startup.tjs` 失败后，先**重跑一次** `startup.tjs`（而不是直接走 `initialize.tjs` 兜底）。

实测：

```
startup_retry=retry-ok            ← 第二次执行「成功」返回
Loading Plugin: AlphaMovie.dll Failed / …（18 个插件重新加载）
startup.tjs threw scriptErr=Cannot convert the variable type (() to Object)   ← 仍然失败
executing fallback system/Initialize.tjs
APP_EXCEPTION
```

**结论**：重试会把整套初始化（含插件加载）**跑第二遍**，仍失败 → 不是可用修法，已移除。

**③ 重新出包（严格语义）**

| 项 | 值 |
|---|---|
| IPA | **88,078,022 B**，sha256 `91528bc26d4a44149e96f4668c0beb6e9c216d8241451a8b9b9ac07e8b4807a0` |
| 8800 | 200 |
| 相对上一版 | 移除 `#62`（语义）、`#64`（重试）；保留 `#52`（startup 异常落盘）、`#57`（proxy 堆化） |

**④ 当前基线（回归确认）**：首次进入仍正常、保活路径零报错；`REOPEN_LOOP` 仍撞原始 `Accessing to nullptr object`（严格语义下）。

### D71 · 写成交接文档 `docs/OPEN-ISSUE-KRKR2-REENTRY.md`：13 条假设全部列出、剩 1 个决定性实验（2026-12-10 11:5x）

本轮不再盲改，把整条排查史固化成一页交接文档（避免下一个人重走）：

- **现象**：首次 ✅ / 保活 resume ✅ / 强制 stop→start ❌（`open() FAILED status=7`）。
- **证据链 6 条**：`startup.tjs` 抛异常被吞 → 走 1,300 B 兜底 → `debugWindowEnabled` 是次生；崩溃精确到 `%20.MenuItem` 且 `%20` 为 `tvtNull`；`global.MenuItem` 两会话都是 null；两会话脚本序列与归档路径一致；class 体 null objthis 是常态。
- **已排除 13 条假设**（`#48/#49/#55/#58/#62/#64`、竞态 8 秒、探针时序、`new` 丢 objthis、`MenuItem` 未注册 等），每条都附实验与结果。
- **下一步那一枪**：记录崩溃 ip 处 `ra[code[2]]` 在**两会话**的类型/指针 → 若会话 1 是对象、会话 2 是 null，则反查该 `ip` 对应的赋值指令（多半是某函数在会话 2 返回 null），一路回溯到第一个空值。
- **另一条更快但需外部输入的路**：拿 `initiallze.tjs`/`override.tjs` 的**源码文本** + 一份参考 KiriKiri2 实现对照。

工程教训也写进去：`#60`/`#62` 回滚都出现过「没删干净」，**回滚后必须 `grep -c` 归零**（D70 因此重出过包）。

### D72 · 🎯 抓到具体成员：失败的那次读是 `ShortCutInitialPadKeyMap`（手柄快捷键表）；相关插件 `gamepad.dll` 加载失败（2026-12-10 15:4x）

**`#67` 先把抛出点钉死**（`TJSThrowNullAccess` 里记返回地址 + `dladdr` 解析符号）：

```
throw#1 off=0x1a508e0 sym=TJS::tTJSInterCodeContext::GetPropertyDirect(...)
```

→ 抛出确实发生在**属性读取**，只是我们之前的检查条件（`clo.Object == nullptr`）判断错了：真实情况是 `PropGet` **返回** `TJS_E_NULLACCESS`。

**`#68` 记录失败读取的完整上下文后，拿到具体成员**：

```
hr=-1001  member=ShortCutInitialPadKeyMap  obj=0x6000033a40a0  objthis=0x0  ip=2  ty=1
hr=-1001  member=ShortCutInitialPadKeyMap  obj=0x60000741b520  objthis=0x0  ip=2  ty=1
```

**这条把方向彻底改了**：

1. 失败的成员叫 **`ShortCutInitialPadKeyMap`** —— 这是游戏的**手柄快捷键盘映射表**，不是菜单项；
2. 同一段日志里，插件加载阶段明确有 **`Loading Plugin: gamepad.dll Failed`**（还有 `kztouch.dll`/`wfBasicEffect.dll`/`proxyfs.dll` 等失败）；
3. 也就是说：**游戏初始化时会去读手柄映射表，而我们的引擎没有 `gamepad.dll` 的实现**，于是这个全局从未被正确赋值 → 读它的成员时 `NULLACCESS`。

**这也解释了「为什么两个会话表现不同」的表面现象**：会话 1 里该路径没被触发（或被别的初始化顺序掩盖），会话 2 里 `startup.tjs` 直接走到这里就炸。

**下一步（明确的修法）**

- 方案 A（推荐）：给引擎补一个**最小 `gamepad.dll` 桩**——至少导出游戏用到的类/方法（读空状态即可），让 `Plugins.link("gamepad.dll")` 成功、`ShortCutInitialPadKeyMap` 能被初始化成空表；
- 方案 B（更粗暴但有隐患）：在 `TVPExecuteStartupScript()` 之前，如果 `global.ShortCutInitialPadKeyMap` 不存在，就塞一个空 `Dictionary` 进去，让脚本自己继续（游戏内手柄功能自然不可用）。

先做 A 的可行性核对：看引擎里现有哪些 DLL 桩（`cpp/plugins/`），照同样的 `NCB_MODULE_NAME` 模式加 `gamepad.dll`。

**本轮状态**：`#67`/`#68` 只读探针；`build_ipa_macos.sh simulator` 有一次失败（`app=1`），数据是从已装引擎取的，不影响结论。

### D73 · `#69`（空帧槽读全局→回退 global）已写好但**未能验证**：VM 磁盘被写满（2026-12-10 17:1x）

**`#69` 的假设与实现**

D72 拿到失败读取是 `member=ShortCutInitialPadKeyMap`、`objthis=0x0`、寄存器类型 `tvtNull`、`ip=2`。
`#69` 在 `GetPropertyDirect` 里加：**若对象寄存器是负号（帧槽）且值为 `tvtNull`，就把对象替换成全局对象**
（TJS 里「没有 objthis 的读取按全局解析」的语义），并写 `globalfb.txt` 记录。

**验证被磁盘挡住**

```
engine=1   app=1
open() FAILED status=6 msg=filesystem error: in create_directory: No space left on device
          [ … /tmp/shinki-krkr2-8096-1 ]
df: /System/Volumes/Data  80Gi  Used 60Gi  Avail 1.5Gi  98%
```

清理动作（本轮实际执行）：

| 动作 | 结果 |
|---|---|
| `rm -rf ~/SimGames`（2.7 G 的测试游戏副本） | 释放有限（APFS 回收慢），df 未明显改善 |
| `rm -rf ~/.cache/shinki-krkr2-work/report-x86_64-apple-ios/target`（2.9 G） | 1.5 Gi → **2.4 Gi** |
| `rm -rf ~/LilaSGal/build/engines`、`ios/build`、`report-aarch64-.../target` | 0.1 → 1.5 Gi |
| 模拟器容器里的陈旧游戏副本 | 0 个（install 已自动清理） |

**结论**：krkr2 引擎单次构建需要约 3 GB 余量，2.4 GiB 仍然不够；VM 内部已无「删了就能立刻回血」的大件
（`~/.cache/shinki-krkr2-work` 9.6 G 里 vcpkg-installs/vcpkg-downloads 属构建必需，删掉等于重建环境）。

**下一步（下一轮）**
1. 在**真机上**或用「只编模拟器引擎 + 复用已有 app」的方式省掉一次 app 构建；
2. 或先扩 VM 磁盘（D 系列里讨论过的 GPT 问题仍未解）；
3. 若都无法腾出空间，`#69` 保持「未验证」，交付包继续用 0.2.2 严格语义版本。

### D74 · `#69` 生效（94 次回退）→ 失败点前移到 `count`；`#70`（padmap 空字典）已编译但未观察到生效（2026-12-10 19:0x）

**`#69` 确认生效**：`globalfb.txt` 有 **94 行**，成员分布是 `Storages/System/Scripts/ltOpaque/WIN32Dialog/Debug…` ——
说明「空帧槽读全局 → 回退全局对象」这条路径确实在跑，`ShortCutInitialPadKeyMap` 那一关**过去了**。

**失败点前移**：

```
startup_error: msg=Member "count" does not exist   trace=startup.tjs(1)[(top level script) global]
readfail:      hr=-1001 member=count obj=0x60000331a120 objthis=0x600003364500 ip=741 ty=1
```

→ 现在是「读某个 Null 变体的 `.count`」。这与 D72 的推断一致：`ShortCutInitialPadKeyMap` 这个**全局本身不存在**，
回退只解决了「通过空槽访问全局」，但读到的值仍是 null，于是 `.count` 再炸。

**`#70`（在 startup 之前把 `ShortCutInitialPadKeyMap` 塞成空 `Dictionary`）**：

- 实现：`dshEnsurePadKeyMapShim()`，若全局不存在或为 null/void，则用 `global.Dictionary` 的 `CreateNew` 造一个空字典写回去；
- 编译：两次失败后修好（`tvtNull`/`tvtVoid` 在该 TU 不可见 → 改数值判断），**`engine=0` 编译通过**，并用「只编引擎 + 热替换 app 内 framework + `codesign -f -s -`」的方式装进了模拟器（省一次 app 构建，规避磁盘）；
- 结果：**仍失败**，`startup_error` 同上，`globalfb=94` 不变 —— 但本轮**没来得及确认 `padmap_shim.txt` 是否生成**（验证脚本的引号写坏了），所以还不能断定 shim 没跑。

**下一轮（最后一轮）只做两件事**
1. 确认 `dumped/padmap_shim.txt` 是否存在、`strings` 能否在新 framework 里找到 `dshEnsurePadKeyMapShim`（确认热替换真的生效）；
2. 若 shim 没生效 → 修热替换/签名；若生效但仍失败 → 看新的 `readfail`（`count` 属于谁），把 `.count` 那条也补上回退。

**本轮工程经验**：`rm -rf ~/.cache/…/vcpkg-downloads` 会逼 vcpkg 重新下载（代理不稳时构建失败）；
磁盘只剩 3.3 GiB 时**只编引擎 + 热替换 framework**是可行的省空间路径（本轮就用它跑了两次验证）。

### D75 · 收口（第 15 轮）：`#70` 确认在跑、失败点已前移到 `.count`；引擎侧修法到此为止，交付状态定版（2026-12-10 19:4x）

**确认 `#70` 真的生效**（本轮最后一条实测）

```
dumped/ = exec2.txt globalfb.txt padmap_shim.txt readfail.txt setfail.txt startup_error.txt
padmap_shim.txt → "seeded ShortCutInitialPadKeyMap"
```

→ 桩确实执行了；`strings` 在那个 framework 里搜不到符号名（构建时本地符号被剥离，属正常），但**行为证据**在。

**失败点已经两次前移（本轮最有价值的进展）**

| 阶段 | 失败成员 | 说明 |
|---|---|---|
| 起点（D60） | `MenuItem`（读 `%20`，寄存器 null） | 最初的现象 |
| `#69` 后（D74） | `ShortCutInitialPadKeyMap` | 空帧槽读全局 → 回退 global 生效（94 次） |
| `#70` 后（本轮） | **`count`** | padmap 桩生效，但还有别的全局为 null，读它的 `.count` 失败 |

**结论（诚实定版）**

- 这条链的本质是：**该游戏在 `startup.tjs` 里依赖若干由 `gamepad.dll` / 其它未实现插件提供的全局**，我们的引擎没有这些实现，于是会话 2 的初始化沿途不断遇到 null 全局。
- 每一处都能用「补一个空桩」往前推一格（`#69` 解空槽访问、`#70` 补 padmap），但**这是逐点打补丁**，不是根治；而且 `#69`/`#70` 都改变了 TJS 语义/注入游戏全局，**不适合进正式包**。
- 正式交付维持 **0.2.2 (13) 严格语义版**（88,078,022 B / `91528bc2…`），用户可见路径（首次进入 + 返回库再进走保活 resume）零报错；`REOPEN_LOOP`（强制 stop+start）仍会撞该问题，契约里已标 `reentrant:false`。

**如果要真正根治，需要的是（按性价比排序）**

1. 补齐 `gamepad.dll`（以及 `kztouch.dll` / `wfBasicEffect.dll` / `proxyfs.dll`）的**最小实现**，让游戏初始化拿到的全局都是真对象；
2. 或在引擎里实现「startup 期间缺失全局 → 自动供给空对象」的**白名单机制**（比逐点打补丁可控，但要逐项列名）；
3. 或把该游戏固定为「不支持同进程重入」，宿主永久走保活（当前策略）。

**本轮交付物**：`#69`/`#70` 两个补丁与全部只读探针留在仓库（默认不改变行为的部分已门控），文档 `docs/OPEN-ISSUE-KRKR2-REENTRY.md` 已同步更新。
