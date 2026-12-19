# LilaSGal 项目记忆（三方协作全记录）

> 版本：2026-12-10 · 整理：DSH（苏苏）· 定位：**这个项目的完整记忆**——谁做了什么、为什么这么做、踩过什么坑、现在卡在哪、下一步该往哪走。
> 读者：本项目的人类维护者，以及任何接手的 AI / 工程师。
> 本文件已脱敏：不含密钥、内网 IP、端口、设备标识、绝对路径中的用户名与本机目录结构。构建机的连接参数请查维护者的私有凭据，不进仓库。

---

## 0. 一句话概括

**LilaSGal 是一个 iOS / iPadOS 上的 galgame（视觉小说）启动器**：把多个日式 AVG 引擎各自编成动态 framework 嵌进 App，用统一的 C ABI（**Shinki ABI v3**）按需 `dlopen`，跑游戏并把画面交给宿主渲染。

- **做**：引擎兼容层 + 原生外壳（SwiftUI + Metal 上屏）+ 引擎识别 + 游戏库管理。
- **不做**：游戏分发、汉化翻译、DRM 绕过、Android / 桌面端、重写上游引擎。
- **合规红线**：主线零 GPL / AGPL / FMOD / JIT；唯一有记录的例外是 ONS 引擎（详见第 5 节）。

---

## 1. 三方分工：这个项目是谁做出来的

项目由三个不同的 AI 助手 + 维护者本人交替推进，各自留下明确的痕迹。仓库共 **101 次提交**（80+ 次来自 DSH，20 次来自维护者账号下的 Antigravity / Neon 侧）。

### 1.1 Neon（Antigravity，2026-12-06 ～ 12-08，约 20 次提交）

**定位：骨架建造者。** 项目从 0 到「能跑起来」这段全是 Neon 的。

- 初始化 Stage 0 脚手架（Rust core + SwiftUI/Metal 外壳 + iOS CI）。
- **Shinki ABI v3 宿主**：`dlopen` + `dlsym("shinki_emu_query")` + 生命周期 + 帧轮询。
- **krkr2 首次真机上屏**：NEON 软渲染 → Metal 纹理上传；FBO / readback cache / 静态帧发布 / teardown 一系列图形修复。
- CHANGELOG 式的图形层修复：`WaitVSync` / `PassThrough` / `vomOverlay` / `UpdateContent` 强制发帧 / 共享 `_postUpdate` 修 FBO 覆盖 / iOS 26 上 `CCDirectorCaller` SIGTRAP 中和。
- **UI**：iOS 26 Liquid Glass 游戏架（Hero CTA、封面墙、动画）、沉浸式阅读体验。
- **数据侧**：VNDB / Bangumi 封面抓取、ZIP 导入、嵌套目录扫描、实时调试导出。
- **CI / 发布**：三个 GitHub Actions 工作流（krkr2 构建、Rust 引擎矩阵、IPA 组装 + Releases 归档，`latest-dev` 滚动 + 版本归档），ccache 加速，Bash 3.2 兼容修复。
- 四个 Rust 引擎的构建器接入（Stage 1），Host 2.0（config / menu / 自适应 60↔15Hz 调频）。
- 版本号 `0.1.1 (2)` → `0.1.2 (3)`。

**Neon 的边界**：**UI / 视觉 / 设计归 Neon**。仓库里 `SettingsView.swift` 等处留有 `TODO(Neon)` 标记，意思是那块等 Neon 来收；DSH 不擅自改 UI 结构。

### 1.2 Claude（`[QK]`，2026-12-09，文档产出）

**定位：外部审查者。** Claude 没有大规模改代码，产出两份高价值文档 + 一次对前人工作的纠错：

- `docs/QK-ROADMAP.md`：目标 / 不做的事 / 架构终态 / **M0–M8 里程碑**（止血可观测 → krkr2 二次进入 → 会话生命周期重构 → krkr2 补满 8 项 → Rust 内核扩容 → 其余引擎补测 → 构建工程化 → 长尾引擎 → 发版稳定性）/ 引擎全表 / 会话模型（`reentrant:false` 契约、framework 常驻不 `dlclose`）/ 可观测性规范（探针必须环境变量门控、只读）。
- `docs/QK-REVIEW.md`：对 36 个项目自有源码文件的检查。**结论直指 DSH 的问题**：
  - `#47` 探针无门控、每会话对 `debugWindowEnabled` 写 4 次再 `DeleteMember` —— **诊断动作本身改写了要查的状态**；
  - `stop()` 无条件 `evictAll()`，`deinit` 又调 `stop()` —— 临时 Session 释放会卸掉在用的 core；
  - `@StateObject` 双重初始化；
  - `dumped/` 诊断文件只追加不清空；
  - 构建脚本里「假 Verified」（`Verified DSH-PATCH-24/26` 后面没有实际检查）、Rust 脚本补丁锚点不匹配只打印 skipping；
  - 并**推翻**了 DSH 当时的主结论：「会话 2 执行两次 `Initialize.tjs` 因预处理器守卫残留」——实际会话 1 执行的是游戏自己的 `system/Initiallze.tjs`（两个 l），`system/Initialize.tjs` 是引擎兜底；`exec2` 序号 #1→#284 连续，证明 `dlclose` 并未真卸载。
- Claude 还给出了「阶段 0 止血 → 阶段 1 查清二次进入 → 阶段 2 会话生命周期重构 → 阶段 3 数据迁 Rust → 阶段 4 工程卫生」的执行顺序，与 QK-ROADMAP 的 M0–M2 对应。

**Claude 的纠错被采纳了**（`#47` 后来被 DSH 改成只读 + 环境变量门控；`reentrant:false` 契约写进 manifest；spdlog 打点问题被证实）。

### 1.3 DSH / 苏苏（2026-12-08 ～ 12-10，约 81 次提交）

**定位：引擎侧与运行时。** 五引擎构建接线、真机/模拟器验证、诊断、出包、文档，以及那条至今未修完的 krkr2 二次进入 bug。

主要产出：

1. **构建接线**：`scripts/build_krkr2_ios.sh`（约 200 KB，全部 krkr2 补丁以 python heredoc 形式写在里面，每段带 `grep` 门控 + `Verified` 输出）、Rust 引擎脚本的 E1–E10 修（py3.10 语法降级、iOS 交叉白名单、target 切换、`JAVA_HOME`、架构感知校验、py312 + `VCPKG_PYTHON3`、离线安全 fetch、放宽 host 检查、**siglus wgpu `required_limits: adapter.limits()`** 修 iOS 上 `max_inter_stage_shader_variables 16>15` 建不到设备）。
2. **引擎产物矩阵**：5 引擎 ×（设备 arm64 + 模拟器 x86_64）全部编成，`nm` 验 `shinki_emu_query` 导出。
3. **端到端验证**：siglus_rs 合成工程 `open() OK 1280×720`（并纠正自己「字体要额外打包」的误判——字体内嵌）；krkr2 真游戏首次进入 `open() OK 1920×1080`。
4. **会话保活**：`GameSessionKeeper`（keep / peek / take / drop）+ `PlayerContainerView` 的 `keepSessionForLater()` / `adoptKeptSessionIfAvailable()`，作为 krkr2 二次进入的**兜底**（不是根治）。
5. **诊断工具链**：`tools/xp3dump4.py`（照 `XP3Archive.cpp` 的 `Init()` / `FindChunk()` 实现，46,976 个文件可导出）；接入 `tjs2dec` 反汇编（`xmoezzz/tjs2Decompiler`），把 `system/Initialize.tjs` 的真实逻辑读出来。
6. **诊断探针**（全部写进构建脚本、多数环境变量门控）：`#46` 属性写入失败现场 `setfail.txt`、`#47` 每会话 global 指纹 `dbgwin.txt`（后改只读）、`#51` 脚本执行追踪 `exec2.txt`、`#52` startup 异常落盘 `startup_error.txt`、`#53` null 读 `nullread.txt`、`#56` `new`/class 上下文追踪 `newtrace.txt`、`#59` 属性读指令 IP `gpdnil.txt`、`#67` 抛出点符号 `nullthrow.txt`、`#68` 失败读 `readfail.txt`。
7. **验证钩子**：`LILAS_SIM_ENGINE_SELFTEST` / `AUTO_GAME` / `AUTO_MODAL` / `RESCAN` / `REOPEN_LOOP` / `KEEPALIVE_TEST`，以及引擎侧 `LILAS_PROBE_GLOBAL` / `DUMP_ONCE` / `SKIP_UNINIT` / `NO_EVICT` / `UNINIT_VM_ONLY`。
8. **发版**：0.1.3 (4) → 0.1.4 (5) → 0.1.5 → 0.1.8 (9) → 0.1.9 (10) → 0.2.0 (11) → 0.2.1 (12) → **0.2.2 (13)**，每版都带体积与 sha256。
9. **文档**：`PROJECT-BRIEF.md`（给接手者）、`PROJECT-MANUAL.md`（详细操作手册）、`ENGINE-BRINGUP.md`、`ENGINE-ACCEPTANCE.md`（8 项验收矩阵）、`RUST-REPORT.md`（语言选层评估）、`PLAN-KRKR2-SESSION2.md`、`DSH-HANDOVER.md`、`DSH-CHANGELOG.md`（**D1–D75**，含每次失败尝试与回滚原因）、`OPEN-ISSUE-KRKR2-REENTRY.md`、`ONS-PLAN.md`。

### 1.4 维护者本人的决定（需求侧，都影响过实现）

- 「ipa 包只是做出来放到 GitHub 就好了，验证用虚拟机的这个帮我安装上去」——所以仓库里同时有「出包」与「自动装进模拟器验证」两条链。
- 「下次先这样子测试，同时构建 ipa」——**测试与出包并行**，不再二选一。
- 「这个开关为什么要做成这样，这个标记一下到时候让 neon 来，设置 → 游戏体验 → 打开「自动确认游戏提示」」——UI 归 Neon，代码留 `TODO(Neon)`。
- 「你下次不要测试，我来测试，给我需要的详细测试流程就行，测试完你读日志就行（除非我睡觉了不能测试否则优先我来测试）」——用户亲自测试优先。
- 「bbb，我要根治，你直接看看现在的 logs 对照源码一次改好不行吗，然后 ipa 先给我，我实际在手机上试试」——优先「先给包」。
- 「先别修了」+ 本文要求——暂停 bug 攻关，转入记忆沉淀。

---

## 2. 代码地图与规模（实测）

```
LilaSGal/
├─ engines/manifest.json        6 条引擎 pin（5 启用 + ONS 待接）：repo / commit / license / abi / render_mode / reentrant
├─ rust/lilas-core/             5 文件 / 830 行：detector.rs（22 个引擎 id 规则打分）+ ffi.rs + tools.rs + tests
├─ ios/LilaSGal/                18 文件 / 6,736 行（SwiftUI + Metal）
│   ├─ App/LilaSGalApp.swift          入口 + 模拟器钩子
│   ├─ Engine/ShinkiEngineSession.swift  ABI 调用核心：load / open / control / stop / evictAll / 帧轮询
│   ├─ Engine/EngineRegistry.swift      Frameworks/ 内引擎发现
│   ├─ Engine/GameSessionKeeper.swift   会话保活
│   ├─ Player/PlayerContainerView.swift 渲染容器 + start / keep / adopt + 模拟器 loop
│   ├─ UI/LibraryView.swift             游戏库（封面墙、导入、扫描）
│   ├─ UI/SettingsView.swift            设置（含「自动确认游戏提示」开关，TODO(Neon)）
│   └─ Bridge/*                        Shinki ABI 的 C 结构体
├─ scripts/                     6 个：build_krkr2_ios.sh（约 200 KB，补丁全在里面）、
│                               build_shinki_rust_engine_ios.sh、build_rust_ios.sh、
│                               build_ipa_macos.sh、build_ons_ios.sh（骨架）
├─ tools/                       xp3dump4.py（XP3 解包）、emit_siglus_probe.rs（造最小 Siglus 工程）
├─ .github/workflows/           3 个：build-engine-krkr2.yml / build-engines-rust.yml / build-ios-ipa.yml
├─ docs/                        13 份文档（索引见第 12 节）
└─ out/                         交付物（IPA + sha256）
```

---

## 3. 关键概念（读代码前必须知道）

| 概念 | 含义 |
|---|---|
| **Shinki ABI v3** | 引擎 dylib 导出的 C 接口：`shinki_emu_query(&info)` 拿能力描述，`open(...)` 起会话，`control(...)` 传控制，宿主轮询帧。结构体定义在 `ios/LilaSGal/Bridge/`。 |
| **render mode** | `cpu_rgba8`：引擎把帧放进内存，宿主上传纹理（krkr2 / siglus 实测走这条）。`native_view`：引擎自己画到 CAMetalLayer。 |
| **会话保活** | 返回游戏库时**不销毁**引擎会话，只 `setPaused(true)` 并把会话与 security-scope 交接给 `GameSessionKeeper`；再进同一游戏用 `init(adoptedSession:)` 直接 resume。是 krkr2 二次进入 bug 的**兜底**，代价是退出后仍占内存。 |
| **`reentrant`** | manifest 里的引擎契约：能否同进程 `stop()`+`start()` 反复。做不到的标 `false`，宿主必须走保活或提示重启 App。**krkr 目前是 `false`**。 |
| **detector 规则** | `rust/lilas-core/src/detector.rs`：「文件名 + 魔数 + 组合」打分取最高。例：`XP3` 魔数 → krkr 85；`startup.tjs` → krkr 45；`Gameexe.ini + Scene/*.x` → siglus 60；`Seen.txt` → reallive 65。 |
| **引擎 tarball** | 构建产物 `<fw>-ios-arm64.tar.gz`（设备）与 `<fw>-ios-sim-x86_64.tar.gz`（模拟器），解包后进 `ios/Vendor/` 或设备构建。 |

---

## 4. 许可证红线（不要破坏）

`engines/manifest.json` 的 `policy`：

```json
{ "zero_gpl": true,
  "allowed_licenses": ["MIT","Apache-2.0","BSD-2-Clause","BSD-3-Clause","ISC","MPL-2.0","LicenseRef-KiriKiri2"],
  "ios_isolation": "embedded_dynamic_framework_dlopen" }
```

已内置 5 个引擎全部落在这个白名单里：

| id | framework | 覆盖生态 | 语言 | 许可 |
|---|---|---|---|---|
| `krkr` | `krkr2` | KiriKiri2 / Z | C++ | `(MIT OR Apache-2.0) AND LicenseRef-KiriKiri2` |
| `siglus` | `siglus_rs` | SiglusEngine / RealLive / AVG32 / UK2 | Rust | MPL-2.0 |
| `ethornell` | `ethornell_rs` | BGI / Ethornell | Rust | MPL-2.0 |
| `fvp` | `rfvp` | FVP / Favorite | Rust | MPL-2.0 |
| `softpal` | `sena_rs` | SoftPAL | Rust | MPL-2.0 |

---

## 5. ONS 引擎：唯一的 GPL 例外（三个条件必须同时满足）

见 `docs/ONS-PLAN.md` 与 `QK-ROADMAP.md §0`。决策日期 2026-12-09。

1. **独立 framework**：`LilaONS.framework`，不与其他引擎或 App 主体共享 GPL 代码；出事时只需拿掉这一个模块。
2. **源码公开**：ONS 部分源码与我们的修改完整公开，仓库地址写进 App「关于」页。
3. **许可与声明随包**：IPA 内带 GPL-2.0 全文 + Ogapee / jh10001 / YuriSizuku 的版权声明。

现状（截至 2026-12-10）：**只做了开工三件套**——manifest 里 `ons` 条目（`enabled:false`、`commit:"PENDING"`、`license_exception:true`）、`scripts/build_ons_ios.sh` 骨架（源缺失时 `exit 2` 并打印 TODO）、`docs/ONS-PLAN.md`（三条硬条件、三条技术路线，推荐路线 A：fork ONScripter-Yuri/Jh + 写 Shinki ABI shim）。**没有 fork、没有 pin commit、现在不可构建。**

---

## 6. 构建环境（脱敏版）

- **只在 macOS 上构建**（iOS 必需）。开发环境是一台 macOS 虚拟机（QEMU），Xcode 26.x，模拟器 iPhone 17 / iOS 26.5。
- 连接方式与凭据由维护者私下保管，**不进仓库**。
- VM 内必需工具链（缺一就编不过）：
  | 依赖 | 用途 |
  |---|---|
  | cmake / ninja / pkg-config / ccache | 全部引擎 |
  | Temurin JDK 17 | ethornell（ruffle 的 `build.rs` 要 `javac`） |
  | CPython 3.12 | vcpkg 的 meson 要求 ≥3.10 |
  | rustup（含 iOS target） | Rust 引擎 |
  | Metal Toolchain | App 编译（缺失报 `cannot execute tool 'metal'`，用 `xcodebuild -downloadComponent MetalToolchain` 补） |
- **网络**：VM 需经宿主机代理出网（宿主机跑代理客户端，VM 侧通过反向 SSH 隧道指向它）。**代理客户端会自己退出**，构建前先探活（`curl -x <proxy> https://github.com/ --max-time 8`，要 200）。

### 命令速查

```bash
# 进 VM 后
export PATH=$HOME/tools/bin:$HOME/.cargo/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
export http_proxy=<proxy> https_proxy=$http_proxy ALL_PROXY=$http_proxy

# krkr2 引擎（模拟器 / 设备）
LILAS_ENGINE_WORK_DIR=$HOME/.cache/shinki-krkr2-work \
VCPKG_BINARY_SOURCES=files,$HOME/.cache/shinki-krkr2-work/vcpkg-binary-cache,readwrite \
  bash scripts/build_krkr2_ios.sh x86_64-apple-ios     # 设备换成 aarch64-apple-ios

# Rust 引擎
LILAS_ENGINE_TARGET=x86_64-apple-ios bash scripts/build_shinki_rust_engine_ios.sh siglus

# App / IPA
bash scripts/build_ipa_macos.sh simulator    # → ios/build/simulator/...
bash scripts/build_ipa_macos.sh device       # → out/LilaSGal-unsigned.ipa

# 装进模拟器
xcrun simctl install booted <LilaSGal.app>
```

---

## 7. 测试与诊断

### 7.1 环境变量钩子

| 变量 | 作用 |
|---|---|
| `LILAS_SIM_ENGINE_SELFTEST=1` | 逐个 `dlopen` 所有 framework + `dlsym("shinki_emu_query")`，验证「打包 / 签名 / 嵌入 / ABI」四层 |
| `LILAS_SIM_AUTO_GAME=<标题>` | 启动后自动打开该游戏 |
| `LILAS_SIM_AUTO_MODAL=1` | 自动确认「提示类」弹窗（对应设置里「自动确认游戏提示」开关） |
| `LILAS_SIM_RESCAN=1` | 强制重扫游戏库 |
| `LILAS_SIM_REOPEN_LOOP=<n>` | 自动「进 → 退 → 再进」n 次，复现二次进入问题 |
| `LILAS_SIM_KEEPALIVE_TEST=1` | 跑一次 keep → adopt 会话交接 |
| `LILAS_PROBE_GLOBAL=1` / `LILAS_PROBE_GPD=1` | 引擎侧探针（global 指纹 / 属性读指令 IP），默认关闭 |
| `LILAS_DUMP_ONCE=1` | 一次性 dump 指定 storage |
| `LILAS_SKIP_UNINIT` / `LILAS_NO_EVICT` / `LILAS_UNINIT_VM_ONLY` | krkr2 teardown 诊断三开关 |

### 7.2 诊断文件（App 容器 `Documents/` 下）

| 文件 | 内容 | 由谁写 |
|---|---|---|
| `Logs/last_launch.log` | 启动诊断：AppVersion、引擎、`open()` 结果、TJS 异常堆栈、寄存器 dump | App + 引擎 spdlog |
| `dumped/startup_error.txt` | `startup.tjs` 抛出的异常原文（被上游吞掉的那条） | `#52` |
| `dumped/setfail.txt` | 属性写入失败现场：`hr / name / obj / objthis / flags` | `#46` |
| `dumped/dbgwin.txt` | 每会话 global 指纹（**只读**版本） | `#47` |
| `dumped/exec2.txt` | 每次脚本执行的名称 + 解析到的归档路径 | `#51` |
| `dumped/nullread.txt` / `readfail.txt` | 空对象读 / 属性读失败现场 | `#53` / `#68` |
| `dumped/newtrace.txt` | `CreateNew` 类实例化 + 以 null objthis 进入的函数 | `#56` |
| `dumped/gpdnil.txt` | 属性读的精确指令 IP（门控） | `#59` |
| `dumped/nullthrow.txt` | `TJSThrowNullAccess` 的调用者符号 | `#67` |

> **纪律**：高频探针必须**只在命中时写一行**并默认关闭；一旦每秒写几百行，会改变时序、掩盖 bug（这条是用两轮时间换来的）。

---

## 8. 引擎验收矩阵（`docs/ENGINE-ACCEPTANCE.md` 的 8 项）

A1 启动 / A2 二次进入 / A3 存档读档 / A4 菜单右键 / A5 视频 / A6 字体 / A7 分辨率 / A8 崩溃恢复。

| 引擎 | 打包 + ABI | 当前得分 | 说明 |
|---|---|---|---|
| krkr2 | ✅ | **1.5 / 8** | A1 ✅（真游戏 1920×1080）、A2 ⚠️（保活兜底，非根治）、A6 ⚠️ |
| siglus_rs | ✅ | **2 / 8** | A1 ✅（合成工程 1280×720）、A6 ✅ |
| ethornell_rs | ✅ | 0 / 8 | 无真游戏验证 |
| rfvp | ✅ | 0 / 8 | 无真游戏验证 |
| sena_rs | ✅ | 0 / 8 | 无真游戏验证 |

**纪律**：打包 / `dlopen` / ABI 导出**不算**这 8 项；没有实测截图或日志，只能写「已集成，未验证」。

---

## 9. 交付物与版本历史

| 版本 | 主要变化 |
|---|---|
| 0.1.1 (2) | Neon：krkr2 上游零 GPL 同步 + 7 插件 |
| 0.1.2 (3) | Neon：PSB v4、30s 启动超时、`KAGParserEx` AddRef UAF、自动横屏 |
| 0.1.3 (4) → 0.1.4 (5) | DSH：iOS 图形缓存 512→192 MB、teardown 失败不再永久锁死 |
| 0.1.5 | DSH：自动确认提示类弹窗（`[DSH-AUTO-MODAL]`） |
| 0.1.8 (9) | DSH：**会话保活上线**（绕开 krkr2 二次进入） |
| 0.1.9 (10) | DSH：siglus 设备版带 wgpu 限额修复 + 探测规则进主线 |
| 0.2.0 (11) | DSH：整夜成果打包（五引擎矩阵、自检钩子、保活验证） |
| 0.2.1 (12) | DSH：`#47` 只读化、`#52/#53/#54` 诊断、ONS 开工 |
| **0.2.2 (13)** | DSH：干净包（移除海量写盘探针）、双架构 + 设备 IPA 重建、用户路径实测零报错 |

**当前交付（唯一有效包）**

| 项 | 值 |
|---|---|
| 文件 | `out/LilaSGal-unsigned.ipa` |
| 大小 | **88,078,022 B** |
| sha256 | `91528bc26d4a44149e96f4668c0beb6e9c216d8241451a8b9b9ac07e8b4807a0` |
| 版本 | 0.2.2 (13)，严格 TJS 语义 |

**用户可见路径（实测零报错）**

```
open() OK raster=1920x1080 stride=7680 fmt=1
[DSH-KEEPALIVE] keep session key=<uuid>|<游戏标题>
[DSH-KEEPALIVE-TEST] adopt() → resumed phase=paused
startup_error=none
```

即「进游戏 → 返回库 → 再进」走保活 resume 全程正常；只有强制 `stop()`+`start()` 才会撞第 10 节那个问题。

---

## 10. 主线未解问题：krkr2「返回库后再进」（截至 2026-12-10）

### 10.1 现象

| 场景 | 结果 |
|---|---|
| 首次进入游戏 | ✅ `open() OK raster=1920x1080` |
| 返回库 → 再进（走保活 resume） | ✅ 正常（绕过重新初始化） |
| 强制 `stop()` → `start()`（`REOPEN_LOOP`） | ❌ `open() FAILED status=7` → App 弹 `KRKR_NATIVE_EXCEPTION` |

严格语义下的错误：

```
Accessing to nullptr object
@line(1) initialize.tjs
trace: override.tjs[KAGWindow_createMyMenus]
   <-- override.tjs[KAGWindow_createMenus]
   <-- mainwindow.tjs[KAGWindow]
   <-- initiallze.tjs
   <-- startup.tjs
```

### 10.2 已确认的证据链（按时间）

1. `startup.tjs` 在会话 2 抛异常，被上游**吞掉**（只进 spdlog，不进 App 日志），随后走兜底 `system/Initialize.tjs`（1,300 B）；兜底脚本写 `debugWindowEnabled` 时才暴露「只读属性」错误 → **`debugWindowEnabled` 是次生现象**。
2. 归档里同时存在 `system/Initiallze.tjs`（26 KB，游戏真初始化）与 `system/Initialize.tjs`（1,300 B，引擎兜底）；会话 1 走前者，会话 2 因 startup 失败走后者。
3. 崩溃精确到指令：`VM_GPD` 读 `%20.MenuItem`，`%20` 是**本地寄存器且值为 `tvtNull`**（`#53`/`#59` 实测 `code2=20 tgt_ty=1`）。
4. `global.MenuItem` 在**会话 1 也是 null**（`#61` 实测 `rc=0 ty=1`）→ 与「类/全局是否注册」无关。
5. 会话 2 的脚本执行序列与归档解析路径与会话 1 **完全一致**（`Menus.tjs` ← `data.xp3`、`MainWindow.tjs` ← `patch.xp3`、`Override.tjs` ← `data.xp3`）。
6. 「class 上下文以 null objthis 进入」是**常态**（单会话 700+ 次），不是异常特征。
7. `TJSThrowNullAccess` 的抛出者经 `dladdr` 确认是 `tTJSInterCodeContext::GetPropertyDirect`（属性读取，不是调用）。
8. 失败读取的成员最终定位为 **`ShortCutInitialPadKeyMap`**（游戏的手柄快捷键盘映射表），同时插件加载日志明确有 `Loading Plugin: gamepad.dll Failed`（还有 `kztouch.dll` / `wfBasicEffect.dll` / `proxyfs.dll` 等失败）。
9. 加 `#69`（空帧槽读全局 → 回退 global 对象）后实测触发 **94 次**，`ShortCutInitialPadKeyMap` 那关通过，失败点前移到 **`.count`**；
10. 加 `#70`（startup 前把 `ShortCutInitialPadKeyMap` 塞成空 `Dictionary`）确认执行（`dumped/padmap_shim.txt`），失败点仍停在 `.count`。

### 10.3 已排除的假设（13 条，别再重走）

| # | 假设 | 实验 | 结果 |
|---|---|---|---|
| 1 | framework 卸不掉导致状态残留 | `dlclose` 对比 / `LILAS_NO_EVICT` | ❌ 无关 |
| 2 | 跳过 uninit 就能过 | `LILAS_SKIP_UNINIT` / `LILAS_UNINIT_VM_ONLY` | ❌ 无关 |
| 3 | 脚本 global 只读 | 四路 `PropSet` + `PropGet` | ❌ 可写 |
| 4 | `System` 对象只读 | 同上 | ❌ 可写 |
| 5 | 失败时「删成员 + 重试」 | `#48` | ❌ 触发脚本 305 次自递归 |
| 6 | 失败时用 `TJS_IGNOREPROP` 覆盖 | `#49` | ❌ 同上 |
| 7 | objthis 为 null 时回退 global | `#55`（入口） / `#58`（读取点） | ❌ 无效（判定寄存器也选错过一次） |
| 8 | 宿主停机/启动太快（竞态） | `stop→start` 间隔 2.5s → **8s** | ❌ 照样崩 |
| 9 | 探针太"重"才不崩 | 加大落盘（`#59` 16 万行） | ⚠️ 会掩盖崩溃，属**时序干扰**，不是修复 |
| 10 | 引擎 `new` 丢 objthis | `#56` 记录 `NEW class=KAGWindow dsp=非空` | ❌ `new` 正常 |
| 11 | `MenuItem` 未注册 | `#61` 单行探针 | ❌ 两会话都存在但为 null |
| 12 | 容忍 null 读即可 | `#62`（null 读→void） | ❌ 只是把错误推到 `Cannot convert (() to Object)` |
| 13 | startup 一次性重试 | `#64` | ❌ 重跑整套初始化（18 个插件重载）仍失败 |

### 10.4 当前判断与下一步

**判断**：该游戏 `startup.tjs` 依赖 `gamepad.dll` 等**本引擎未实现插件**提供的全局；每补一个桩只能把失败前移一格，`#69`/`#70` 都改变 TJS 语义或注入游戏全局，**不进正式包**。

**根治法（性价比排序）**

1. 补 `gamepad.dll` / `kztouch.dll` / `wfBasicEffect.dll` / `proxyfs.dll` 的**最小实现**（让游戏初始化拿到的全局都是真对象）；
2. 引擎侧做「startup 期缺失全局 → 白名单自动供给空对象」机制（比逐点补丁可控，但要逐项列名）；
3. 固定 `reentrant:false`，宿主永久走保活（**当前策略**，用户侧体验已是零报错）。

**另一条更快的路**：拿到 `initiallze.tjs` / `override.tjs` 的**源码级文本** + 一份参考 KiriKiri2 实现对照该段菜单构建逻辑——目前手上只有字节码 + `tjs2dec` 反汇编，缺这一层。

### 10.5 一条被推翻但值得记的旧判断

DSH 在 D53–D56 一度认定「会话 2 的失败对象带陈旧 `debugWindowEnabled`」；Claude 在 QK-REVIEW 里指出这是 `#47` 探针自己改写状态造成的假象。**采纳 Claude 的结论**：该方向已废弃。

---

## 11. 已知坑（按踩到频率）

1. **磁盘满**（最常见）：每个引擎 `cargo-target` 2–3 GB，VM 只有 80 GiB。满盘报错会伪装成 `git index.lock 损坏` / `vcpkg crash` / `rustc rmeta` 失败。编完立刻 `rm -rf build/engines/<id>/cargo-target`；一次性回收用 `rm -rf ~/LilaSGal/build/engines`。**删了文件 df 不一定立刻回血**（APFS 回收慢）。
2. **代理客户端自己退出** → VM 里 `Failed to connect to 127.0.0.1 port <proxy>` → vcpkg 拉不下来 → 引擎编译失败。构建前先探活。删掉 `vcpkg-downloads` 会逼它重新下载，代理不稳时直接构建失败。
3. **Metal Toolchain 丢失**（VM 重装/回滚后）→ `cannot execute tool 'metal'`。
4. **`spdlog` 在 `tTVPApplication::Run()` 与 `tjsInterCodeExec.cpp` 里不进 App 日志** → 那些位置必须用 `FILE* + fprintf`。这条曾把「日志丢失」误判成「函数没被调用」。
5. **补丁脚本的引号与锚点**：`build_krkr2_ios.sh` 全是 python heredoc，改一次错一次；锚点会因重复出现变成 `anchor count=2/3`；`tvtNull` 这类枚举在部分 TU 不可见；`tString().AsStdString()` 要套 `ttstr(...)`。**一次性诊断优先直接改 VM 缓存源码**，跑完 `git checkout --` 还原，不要写进构建脚本。
6. **回滚必须 `grep -c` 归零**：`#60`（大括号写坏）与 `#62`（语义补丁）都出现过「以为回滚了、其实还在包里」，导致拿被改坏的引擎去验证，白跑两轮，并且**因此重出过一次包**。
7. **`dlclose` 不真卸载**含 ObjC 类的 framework → 别指望「重载即重置状态」。
8. **模拟器每次 install 新建容器** → savedata 路径变、游戏会重新弹首次提示（那是游戏自己的提示，不是 bug）。
9. **编码**：项目内 Markdown / 记忆文件统一 **UTF-8 无 BOM + CRLF**；PowerShell 追加时正文必须用单引号 here-string（反引号会被转义成控制字节）。

---

## 12. 文档索引

| 文件 | 用途 |
|---|---|
| `docs/PROJECT-BRIEF.md` | **给接手者的完整说明书**：边界、现状、架构、目录地图、构建、诊断、验收、已知问题、纪律、路线 |
| `docs/PROJECT-MANUAL.md` | 详细操作手册（15 节，绝对路径级） |
| `docs/ARCHITECTURE.md` | 原架构说明（较早，仍有效） |
| `docs/ENGINE-BRINGUP.md` | 引擎构建 / 接线手册：矩阵、VM 依赖、补丁清单、自检、坑 |
| `docs/ENGINE-ACCEPTANCE.md` | **8 项验收矩阵**（把「能跑」与「完全适配」分开量化） |
| `docs/DSH-CHANGELOG.md` | **D1–D75 逐条变更**，含每次失败尝试与回滚原因（排查历史全在这） |
| `docs/DSH-HANDOVER.md` | 夜间交接：补丁号、钩子、VM 环境、下一步 |
| `docs/PLAN-KRKR2-SESSION2.md` | krkr2 二次进入的根因计划 + 执行进度 |
| `docs/OPEN-ISSUE-KRKR2-REENTRY.md` | 该 bug 的**交接文档**：现象 / 证据链 / 13 条已排除 / 下一步那一枪 |
| `docs/ONS-PLAN.md` | ONS 开工方案（GPL 三条件、三路线、7 步） |
| `docs/RUST-REPORT.md` | 语言选层评估（Swift / Rust / C++ 各该待在哪层） |
| `docs/QK-ROADMAP.md` | Claude 的项目计划书（M0–M8 里程碑、引擎全表、会话模型） |
| `docs/QK-REVIEW.md` | Claude 的代码检查报告（P0 问题、二次进入重新梳理、分模块清单） |

---

## 13. 术语表

| 词 | 意思 |
|---|---|
| KAG / TJS2 | KiriKiri 的脚本语言与运行时；`startup.tjs` / `initiallze.tjs` / `override.tjs` 是游戏侧初始化脚本 |
| XP3 | KiriKiri 的归档格式；本项目用 `tools/xp3dump4.py` 解包 |
| `tjs2dec` | TJS2 反汇编 / 反编译工具（`tjs2dec disasm <file.tjs>`），用于读字节码 |
| `tvtNull` / `tvtVoid` | TJS 变体类型：Null（有值但为空）与 Void（未定义） |
| objthis / proxy | 脚本函数调用时的 `this` 与 `%-2` 代理槽 |
| `dlopen` / `dlsym` | 运行时加载动态库 / 取符号；本项目引擎靠这个隔离 |
| IPA | iOS 安装包；本项目产出 unsigned，由用户自签（SideStore / AltStore / LiveContainer） |

---

## 14. 给下一位接手者的话

1. **先读 `PROJECT-BRIEF.md`，再读 `DSH-CHANGELOG.md` 末尾 20 条**，然后才动手。这个项目的坑几乎都写在文档里，重走一遍很贵。
2. **一次只动一个变量**。这条 bug 拖了三个夜晚，一半原因是多点开花改探针，把自己证据链搞乱。
3. **诊断代码不能改被查状态**（`#47` 的教训），探针必须默认关闭、只在命中时写一行。
4. **回滚要验证**（`grep -c` 归零），不要相信注释。
5. **UI 归 Neon**，`TODO(Neon)` 不要擅自实现；引擎/运行时归 DSH 侧。
6. **出包与测试并行**，用户优先自己测，要给可直接照做的测试步骤。
7. 说「修好了」之前，贴 `open() OK` 与截图；说「支持某引擎」之前，对照 8 项验收表。

---

## 15. Muse 修复记录 2026-12-11

> 分支：`muse/fixes-20261211`（基于 main HEAD `6b2b862`，未合入 main，未 push 到 GitHub main；本地分支可 `git checkout main` 回滚，0.2.2 已发布包 sha256 `91528bc2…` 不变）。修复报告：`~/workspace/your_files/LilaSGal-Muse修复报告.md`。用户 2026-12-11 00:21 授权全部修复、自己工作、明天亲自测试；Codemagic 也全权交由 Muse 决定。

### 15.0 本节之前本文件的数字更正（[Muse 2026-12-11]，原文保留在 §2，仅在此更正）

- Swift：§2 写“18 文件 / 6,736 行”，实测 18 文件 / 7,454 行（Swift+Metal 约 7,544 行）。
- lilas-core：§2 写“5 文件 / 830 行”，实测 src 4 文件 883 行（含测试 900 行）。
- detector：§1/§3 写“22 个引擎 id”，实测 23 个。
- scripts：§2 写“6 个”但只列 5 个名字，漏了 `build_ipa_local_vm.ps1`；探针清单漏了 `#65/#66`。
- §11.9 称项目内文件统一 CRLF，但本文件自身是 LF。

### 15.1 Swift（ios/LilaSGal/，9 个文件）

- `Engine/ShinkiEngineSession.swift`：`nextEpochCounter` 改静态锁分配（`epochLock` + `nextEpoch()`）；`deinit` 不再调 `stop()`，只置 `isClosing` + `markCancelled()`（代价：不经 stop 就释放时 native 会话/framework 引用会漏放，属 fail-safe 取舍）；`stop()` 不再无条件 `evictAll()`，改为按 framework 定向 `release()`/引用计数，归零才 evict，`LILAS_NO_EVICT=1` 出口收进 `release()`；boot 线程用 DispatchGroup 在 engineQueue 上排空（5s 超时记日志继续）+ 静态 `bootGate` 锁走完 load+open，`stop()` 收尾按 `sessionEpoch == stopEpoch` 校验才改 phase，三个 main 回调都加 epoch 校验；`load()` 的 dlsym/query/initialize 失败三处抛错前补 `dlclose(handle)`；`evictLocked` 里先调 `moduleOwner.destroy` 再 `dlclose`（全仓此前无 destroy 调用）。
- `Engine/GameSessionKeeper.swift`：加 NSLock 保护 `current/currentKey`（未用 @MainActor，因 Linux 上无法验证 actor 隔离）。
- `Player/PlayerContainerView.swift`：`@StateObject` 去掉声明处默认值，只在 `init` 里 `StateObject(wrappedValue:)` 赋值；`sessionKeepKey` 由 `game.id|game.title` 改为只用 `game.id`；游玩菜单新增“渲染管线”一行显示 `lastPipelineError`；native_view 处只加注释，未删代码（已安装引擎走 cpu_rgba8，`NativeMetalHostView` 只在未安装占位分支）。
- `UI/LibraryView.swift`：peek key 同步改为只用 `item.id`（否则 adopt 永远 miss）。
- `App/LilaSGalApp.swift`：`scenePhase` 变 `.background` 或收到内存警告时调 `GameSessionKeeper.shared.drop()`（窄窗口：peek 后、take 前进后台会误杀一次将 adopt 的会话，重进即可）。
- `Services/ZipExtractor.swift`：总解压上限 2GB、单文件 1GB、文件数 10 万，膨胀前用 central directory 声明大小算账；新增 CRC32 校验（central directory +16 的 crc32 字段，查表法 IEEE）。Zip-Slip 防护与解压算法未改。
- `Services/LaunchDiagnostics.swift`：超大日志截断由“只留头 8KB”改为“头 4KB + 尾 56KB”，截断处留说明行。`log()` 逐行 fsync 未改。
- `Player/MetalFrameCanvasView.swift`：`MetalFrameRenderer` 新增 `lastPipelineError`，`buildPipeline` 分步记错并写 LaunchDiagnostics，`makeRenderPipelineState` 的 `try?` 改 `do/catch`；`draw` 本身不动。
- `UI/DesignSystem.swift`：`CoverArtworkCache` 加上限 100 项 + 插入顺序数组，超限淘汰最久未用，命中移到队尾。
- 未改：`log()` 逐行 fsync；换游戏时旧保活会话仍常驻、引用计数不归零（需另定方案）；`destroy` 的“module owner thread”未定义，本次与 close 同跑 engineQueue。

### 15.2 Rust（rust/lilas-core/src/detector.rs、tools.rs）

- detector：`.pdt` 改循环后补偿（只置标志，循环后 `has_gameexe_ini && has_pdt` 才 +70）；`read_header` 改循环读满；繁体提示（cht/繁體/big5）建议 `big5` 而不是 gbk（简体仍 gbk，`lilas_core.h` 已有 BIG5=3）。
- tools：`copy_dir_safe` 禁止 dst 在 src 内部（返 -1）、src==dst 改规范化比较（canonicalize，失败回退原比较）、超限返 -5 `BUDGET_EXCEEDED` 而不是 -3（真实 I/O 错误仍 -3）；`ensure_krkr_startup_tjs` 创建前用 `symlink_metadata` 检查，symlink 返 -1，已存在普通文件仍 -6。
- 测试：新增 13 个单测（krkr XP3 魔数、siglus 组合、Siglus/RealLive 冲突、预算耗尽、.pdt 顺序、繁体/简体编码、copy 限制、symlink 拒绝等），用唯一临时目录（pid+原子计数），不再用固定名。`cargo test` 16/16 通过（含旧测试），`cargo check` 通过（仅 1 条既有 workspace license 警告）。
- 未改：`ensure_krkr_startup_tjs` 的 TOCTOU 竞态（需 O_EXCL，会改变 -6 语义路径）；`lilas_core.h` 里 `recommended_encoding` 注释仍写 `"gbk" | "sjis" | "utf8"`，实际可返回 `"big5"`，需另起任务同步注释；旧固定名测试未动。

### 15.3 构建脚本与 CI（scripts/，不含 krkr 主脚本）

- `build_shinki_rust_engine_ios.sh`：E2/E5/E8/E9/E10 锚点不匹配由 `skipping + SystemExit(0)` 改为 `::error:: + SystemExit(1)`；E2–E10 移出 E1 的 `if` 嵌套，各自独立判断 core-ci.py 是否存在，缺失时报错退出；入口加 df 检查（<20GB 拒绝并提示清理）。
- `build_ipa_macos.sh`：入口加同款 df 检查。
- `build_ipa_local_vm.ps1`：去掉 tar 的 `--exclude='ios/Vendor'`（曾导致 device IPA 是无引擎壳还成功退出）；`RemoteDir` 由 `~/LilaSGal_build` 改为 `~/LilaSGal`（以 PROJECT-MANUAL.md 为准）。
- `build_ons_ios.sh`：未实现分支 `exit 0` 改 `exit 2`（与源缺失时一致），并加明示未实现的待办行。
- 未改：`.github/workflows/`（只读核对；CI 侧磁盘检查建议未实施）；`build_rust_ios.sh`（磁盘检查已由调用方覆盖）。

### 15.4 krkr2（scripts/build_krkr2_ios.sh，仅此文件；基于转录证据的尽力修复，不是已证明的根治）

- 证据：CafeStella，模拟器 x86_64，REOPEN_LOOP=1；会话 2 `startup.tjs` 抛 `Accessing to nullptr object`，trace 为 `override.tjs KAGWindow_createMyMenus <- createMenus <- mainwindow.tjs KAGWindow <- initiallze.tjs <- startup.tjs`；readfail `hr=-1001 member=ShortCutInitialPadKeyMap ip=2 ty=1`，#69 后变 `member=count ip=741`；nullread 读 MenuItem 时 code2=20（%20）tvtNull；menuread 两会话各 696 行、ip 分布相同；disasm 片段有 `gpd %-7.*22 // count`、`calld getWindowResMenuItem`、`calld add`、`gpd %-2.*6 // MenuItem`。原始 dumped 日志、完整反汇编、ra[code[2]] 两会话对照、VM 都还没有。
- 方案 A 落不下去：TJS Dictionary 自带 `count` 属性，若 `%-7` 就是 #70 种的 Dictionary，`.count` 应返回 0 而不是报 -1001，说明 `%-7` 另有其物，名字和 count 初值都编不出来；猜初值可能让菜单循环跳过，是改游戏逻辑，禁止。退到方案 B：#70 改为白名单循环，当前只有 1 项 `ShortCutInitialPadKeyMap`，缺失/为 null 时才种空 Dictionary，日志改为 `seeded <名字>`；只在 startup 期、只对白名单名字生效，不 blanket 回退。写清这是兜底、不是根治。
- #69/#70/#55/#58 全部保留（逐个理由已写进脚本注释）：#69 删掉则 ip=2 又读不到；#55 删掉则无 objthis 的自由调用直接崩；#58 删掉可能让目前成功的 `%-2` MenuItem 读回归 null。
- 新增诊断 #71（`LILAS_PROBE_RA=1`，默认关）：在 VM_GPD 里，当 `(ip==741 && member=="count") || (member=="MenuItem" && ra 类型为 null)` 时，把 `ra[code[2]]` 的类型与对象指针写一行到 `dumped/radump.txt`（带 pid/ctx/hit 序号），不改控制流、除命中行外零写盘。局限：该 TU 内无会话计数器，会话区分靠 pid + ctx；若 ctx 跨会话复用，靠 hit 序号 + `startup_error.txt` 对照。
- 探针门控（默认全关，诊断能力本身保留）：#46 `LILAS_PROBE_SETFAIL`、#50/#51 `LILAS_PROBE_EXEC`、#53/#68 `LILAS_PROBE_NULLREAD`、#56 `LILAS_PROBE_NEW`、#65 `LILAS_PROBE_MENUIP`、#66 `LILAS_PROBE_NULLCALL`、#67 `LILAS_PROBE_NULLTHROW`；#52 startup_error 保留不门控；#59/#47 已有门控未重复加。#45 的 8 次 PropSet 写改为只读 PropGet（flag 映射见脚本注释，刻意避开 MEMBERENSURE）。
- 假 Verified 清理：19 处“标记已存在即跳过”全部改为“已存在则校验锚点仍被替换，否则 exit 1”；L4471/L4473 两行无检查的重复 Verified echo 已删除（原文保留注释）。
- 打包校验：`otool -D` 只打印改为捕获输出 + `grep -Fq "@rpath/krkr2.framework/krkr2"` 断言，并加 `install_name_tool -id`（与 shinki 脚本同款）；入口加 df 检查（<20GB 拒绝）。
- dumped/ 说明：所有文件都是 `fopen(...,"a")` 追加、启动时从不清空、跨会话累积——这是有意为之，两会话对照需要同一份文件里的两份记录，不要加自动清空；测试前手动清空 `Documents/dumped/*.txt` 再跑。
- 本次分支构建带的补丁与失败点预期：#69、#70（白名单版）、#55、#58、#57 ACTIVE；#45 ACTIVE 只读化；#46/#50/#51/#53/#56/#65/#66/#67/#68 ACTIVE 但默认关闭；#52 不门控；#71 新增默认关；#62/#64 REMOVED。**失败点预期仍停在 `.count` ip=741**（白名单对该名字行为等价、探针门控只减写盘噪声、#45 本就默认关），与 HEAD 相同；0.2.2 停在 `ShortCutInitialPadKeyMap` ip=2。不要把“HEAD 与二进制不一致”再重演：本次分支构建带哪些补丁以本节为准。

### 15.5 Codemagic（codemagic.yaml，仓库根目录新增）

- 仅一个 workflow `ios-simulator`：M2（`mac_mini_m2`）、`xcode: latest`、模拟器构建（`build_ipa_macos.sh simulator`），不签名、不发布、不连 Apple Developer Portal；手动触发（无 `triggering:`，不烧分钟）；超时 60 分钟；artifact 只保留模拟器 .app（`ios/build/simulator/DerivedData/Build/Products/Debug-iphonesimulator/LilaSGal.app`）+ `out/xcodebuild.log`。
- 诚实声明：默认产物是无引擎壳（能启动、空游戏库、打不开游戏），因为 Codemagic 上没有预编的 `ios/Vendor/SimFrameworks/`，且引擎脚本目前不支持 arm64 模拟器目标；模拟器 .app 不能装真机。`LILAS_SIM_ARCH=arm64` 显式写死（M2 是 arm64，不是现有脚本在 Intel 机上默认的 x86_64）。
- TODO（yaml 里已标）：`xcode: latest` 实际解析到哪个版本；artifact 保留期；镜像是否预装 rustup / Metal Toolchain / python3 版本；Rust 工具链版本未 pin。
- 缺口：`build_shinki_rust_engine_ios.sh` 的 case 只接受 `aarch64-apple-ios` / `x86_64-apple-ios`，`aarch64-apple-ios-sim` 直接报 unsupported；krkr2 模拟器构建在 Codemagic 上很可能超 120 分钟上限（GitHub Actions 真机版超时 180 分钟）；E4/E6 的 `$HOME/tools/jdk` / `$HOME/tools/py312` 是本地 VM 路径，Codemagic 上没有。
- 预计耗时（估算）：首次冷缓存 25–45 分钟，命中缓存 10–20 分钟；Free 计划 500 分钟/月。

### 15.6 文档过时标注（docs/，只加标注，未重写）

- `docs/PROJECT-BRIEF.md` §10.4、`docs/PROJECT-MANUAL.md` §10.4：加“已推翻 / 已过时”标注（DeleteMember 方案与预处理器守卫残留结论已被 QK-REVIEW 推翻）。
- `README.md` Phase 2：ONS“洁净室纯 Rust”一句加“已过时”标注，实际决策是 fork GPL 上游路线 A。
- `docs/OPEN-ISSUE-KRKR2-REENTRY.md` 头部：数字更正，“已排除 8 类”应为 13 条。
- `engines/README.md` 顶部：加 render_mode / krkr 许可证 / 引擎 ID 三处不一致标注，以 manifest 与 Swift 实测为准。

### 15.7 自检结果（静态，未做真机/模拟器测试）

- `cargo test -p lilas-core`：16/16 通过（15 单测 + 1 集成测试，跑 3 遍稳定）；`cargo check` 通过（仅 1 条既有 workspace license 警告）。
- `bash -n`：全部 5 个 .sh 通过；`python3 -m py_compile tools/xp3dump4.py` 通过；`codemagic.yaml` 经 Python yaml 校验通过（1 个 workflow）。
- `git diff --stat`：16 个文件改动 + `codemagic.yaml` 新增，1,033 增 / 102 删；`[Muse 2026-12-11]` 标注全仓 100+ 处（krkr 脚本 57 处、Swift 33 处以上、Rust 15 处、其他脚本 12 处以上、codemagic.yaml 21 处）。
- Swift 未编译验证（Linux 上没有 Xcode），等明天真机/模拟器测试。
- PowerShell 语法未用 PowerShell 验证（只人工核对），Windows 上首次跑 `build_ipa_local_vm.ps1` 时留意。

### 15.8 待明天测试项

- REOPEN_LOOP=1/5：看 `startup_error.txt` 是否仍在 createMyMenus 抛错、`readfail.txt` 是否仍是 `member=count ip=741`、`radump.txt` 是否有命中行；探针默认全关，诊断跑必须显式开 `LILAS_PROBE_RA=1 LILAS_PROBE_NULLREAD=1 LILAS_PROBE_GPD=1`，否则 readfail/radump 为空是预期的。
- 正常进出游戏、保活 adopt（改名后仍能 adopt）、App 进后台/内存警告后保活释放、快速“退出→立刻重进”（不应被旧 boot 回调置 .failed/.finished）、`LILAS_SIM_KEEPALIVE_TEST=1`。
- 导入正常 zip（CRC 通过）、>2GB 包（应明确报超限失败）、诊断日志超 256KB 后保留头 4KB + 尾 56KB。
- 若 `open()` 返回 OK：不要只看返回值，确认 `padmap_shim.txt` 有 `seeded ShortCutInitialPadKeyMap`、游戏进到标题/菜单且菜单项真实可用（排除循环跳过导致静默缺菜单的假通过）。
- 若还崩：读 `radump.txt` 两会话的 ty/obj/ctx 对照；拿完整 tjs2dec 反汇编确认 `%-7` 由哪条指令赋值，再决定是给它供真对象、还是修 VM 槽位生命周期；若 `%-7` 是某个全局/类名，把它逐项追加进 #70 白名单，不要 blanket。
- Codemagic：先把本分支 commit + push（本分支未 push），在控制台选分支 `muse/fixes-20261211`、workflow `ios-simulator` 手动触发；看 Preflight 日志核对 Xcode / rustup / Metal Toolchain / 磁盘；变绿后在 Artifacts 区下载 .app，用 `xcrun simctl install booted` 装模拟器。

*本文件随项目演进。最新状态以 `docs/DSH-CHANGELOG.md` 末尾条目与 `docs/OPEN-ISSUE-KRKR2-REENTRY.md` 为准。*

### 15.9 第二阶段（2026-12-11 凌晨，Muse 续做：推送 + ONS + 路线图 3/4/5）

- 推送：Codemagic 的 GitHub App 是给 Codemagic 读仓库的 OAuth，不是 VM 终端 git push 的凭证；VM remote 是 https、无 credential helper、无 token，所以 `git push` 报 `could not read Username`。改走 GitHub 连接器 snapshot-push（只推改动文件，全 UTF-8）：第一阶段 23 个文件 → 远程 f50a394；ONS 11 个文件 → 远程 6cb9839（已核对分支头与 codemagic.yaml SHA）。第三、四、五阶段（20 个文件）截至本节写作时尚未推送，等用户醒后在批准卡片上点一下再统一推一次；若点了“始终允许”以后不用再点。
- ONS（本地 ea48138，已推 6cb9839）：上游选 Onscripter-Yuri（2026-11-21 最后提交 v0.7.7，GPL-2.0，唯一仍在维护的分叉；Jh 是停滞镜像、原版低活跃），已浅 clone 核实布局：根 CMakeLists.txt，无 iOS 构建目标，上游引用的 iOS ObjC 辅助文件不在仓库里。骨架在 `engines/ons/`（GPL-2.0 全文、NOTICE、MODIFICATIONS.md、README、593 行 ABI v3 shim；`open` 未链接时诚实返回 CORE_ERROR，`frame` 无生产者时恒报 UNCHANGED）；`build_ons_ios.sh` phase 3 留 TODO + exit 2。manifest 只补了真实 upstream_repo/commit（c8d053c），commit 仍 PENDING、enabled=false，未建 fork、未伪造 pin。detector 补 5 个 ONS 测试。
- 路线图 3（9004cfe、2e5c898）：LICENSE 改为诚实的状况说明文件（根目录原先无 LICENSE，lilas-core 是 Proprietary，各引擎许可证逐字抄 manifest，不凭空贴 MIT/Apache）；detector 编码改语言启发式（繁体→big5、日文→sjis、简中→gbk，特有字表排除中日共用字）；重进 security-scoped 泄漏修复（adopt 时丢弃了旧 Entry 的 releaseScope）；render_mode 三处统一为 cpu_rgba8（以实测为准）；`lilas_core.h` big5 注释同步；三个 CI workflow 加 df 磁盘检查；log() 加 `LILAS_LOG_BUFFERED=1` 缓冲开关（默认关）；ENGINE-ACCEPTANCE 补 9 个 detector 测试，A1–A8 仍全是未测、未伪造。
- 路线图 4（d708317）：Swift 三处编码冲突统一（Rust 识别优先→用户设置兜底→默认 sjis）；log() 默认开启缓冲 + willTerminate/didEnterBackground 刷盘 + 2 秒定时刷盘（`LILAS_LOG_BUFFERED=0` 可关回）；framework MinimumOSVersion 三处 16.0→17.0；删 krkr #43 探针；Zip 加密条目明确拒绝；书签 stale 刷新；UA 版本取自 Bundle。
- 路线图 5（f5cb0b7）：defaultEncoding 加 UserDefaults 持久化（key `lilas.defaultEncoding`）；M6 补丁迁移 E10——用 GitHub 连接器读工具在 pin 的 siglus_rs commit（3cdd4a80）上核对真实文件（old 文本全文件恰好 1 处），/tmp 临时仓库 `git apply --check` 通过后才入库 `patches/siglus/0010-wgpu-limits-adapter.patch`，构建脚本改成 check 后应用、失败 exit 1；新建 `docs/TEST-GAMES.md`（只记 1 款已知 CafeStella，其余全标未验证）；MinimumOSVersion 全仓扫过，无残留。
- 自检：`cargo test -p lilas-core` 35 单测 + 1 集成全部通过；bash -n、yaml 校验、E10 的 git apply --check 与模拟验证通过；Swift 仍未编译验证（Linux 无 Xcode），等真机/模拟器测试。
- 还剩什么：krkr 根因仍停在 `.count` ip=741；四引擎 A1–A8 全未验证（缺真游戏）；E1/E2/E5/E8/E9 补丁迁移待 VM；ZIP64/流式解压、存档快照回滚是 M4 Rust 迁移范围；“退出当前游戏”是否改走保活、VNDB sexual 标记过滤待产品决定；LilaONS fork 待有组织权限的人建（fork Yuri @ c8d053c），建好后把 `engines/ons/` 移入 fork 再 pin commit。

### 15.10 krkr2 重进根因修好（2026-12-11 下午，Muse 在 VM 上验证通过）

- 新基线（冷启动）：CafeStella 首次进入也失败在 `.count ip=741`，与证据包“会话 1 OK、会话 2 失败”不符——证据包会话 1 是暖状态，冷启动第一次进就失败。
- #71 探针（`LILAS_PROBE_RA=1`，radump.txt）：两次测试完全一致，`ip=741 member=count code2=-80 ty=1`。code2 是字节偏移，sizeof(tTJSVariant)=20，所以 -80 对应 %-4，不是证据包片段里的 %-7；ty=1 是 tvtObject，不是 null。
- #72（根因，`scripts/build_krkr2_ios.sh`）：反汇编证明 ip=741 在游戏 `system/Initiallze.tjs` 顶层，`new Array()` 装 25 个归档名后循环 `Storages.addArchive`；元凶是 #69 本身——条件太宽，对任何负号槽位里的对象都换成 global，真实 Array 被换成没有 count 的 global → hr=-1001。修复只改一个条件：只有槽位真的没有对象（`clo.Object == nullptr`）时才回退 global。重编后冷启动 `open() OK raster=1920x1080`。新 framework MD5 5793edc5，tarball SHA ba512a61。
- #73（重进，同一脚本）：第二会话仍失败在 `MenuItem` 空读，radump 最后命中 `ip=10 member=MenuItem code2=20 obj=0x0`。反汇编证明致命点在 `system/Menus.tjs` 的 `KAGMenuItem.finalize`（object 5）：`global %1`（ip=8）后 `gpd %2, %1.MenuItem`（ip=10）；被 finalize 的是上一局的孤儿对象，其 TJS 实例的 Global 已在 stop() 时释放，`global %1` 得 null，抛 `Accessing to nullptr object`，异常外泄到正在执行的 `createMyMenus` 帧（`tTJSCustomObject::Finalize()` 只 catch `eTJSSilent`）。修复只加一个 catch：在 `tjsObject.cpp` 的 `Finalize()` 里 catch `eTJS`（`eTJSError`/`eTJSScriptException`/`eTJSVariantError` 的基类），finalizer 抛错不再 abort 触发释放的无关帧，也不再跳过其后的原生 `Invalidate()` + `DeleteAllMembers()`。重编后 `REOPEN_LOOP=1` 第二会话 `open() OK`（237 次 ip=10 空读全被接住，全菜单建成），首次进入不受影响。新 framework MD5 61834a71，tarball SHA 7fd6771d。
- 残留非致命：两会话各一次 `readfail.txt` 的 `member=ShortCutInitialPadKeyMap ip=2 hr=-1001`（#70 播种未覆盖该读取路径），不阻断 open，待单独立项。
- 构建注意：裸 SSH 环境 PATH 缺 `~/tools/bin` 会撞上 bison 2.3（要求 >= 3.8.2）失败，重编时固定 `PATH=$HOME/.cargo/bin:$HOME/tools/bin:...`；构建输出放 /Volumes/Build（120GB 盘），系统盘只剩 ~8.5GB。

### 15.11 krkr2 生命周期根因：#31 本身是错的，#75 撤销其 clear()（2026-12-11 下午，Muse 审计+VM 验证）

- 全量测试新失败（14:26–14:34 CST）：`REOPEN_LOOP=5`（6 会话）前 4 会话正常，第 5、6 会话 `open() OK` 后自行退出，日志 `UnhandledExc[ScriptErr] Accessing to nullptr object trace=event` → Information 弹窗 → `KRKR_FINISHED exit_code=0`。与 #73 的 finalize 泄漏不同（1185 次 ip=10 空读全被 #73 接住）。Yi 要求停逐点探针/补丁，改通读 krkr 会话生命周期代码 + 一套综合诊断。
- 审计结论 1（dlclose 从不真卸载）：krkr2.framework 内有 ObjC 类（cocos2d 的 CCDirectorCaller、CCAccelerometerDispatcher 等，带 shinki_krkr2_ 前缀），Darwin 下含 ObjC 类的镜像卸不掉；static 计数器跨 dlclose 从 #1 计到 #2。每局 TJS VM 销毁重建，活下来的是被 C++ 侧拿着的对象。
- 审计结论 2（#31 本身是错的）：#31 在每次 boot 时清空 at-exit 注册表，理由是“每局都会注册新的 handler”——但 29~30 个 `static tTVPAtExit` 全是 load 时静态构造，没有任何一处在 init 里注册。从第 2 会话起 `TVPSystemUninit` 的 teardown 面对空注册表：事件队列、定时器、窗口、连续事件回调、音频流、Storage 缓存全都不拆，孤儿对象逐局累积，最终事件分发碰到已释放 Global 的对象而抛空指针。
- 诊断 #74（`LILAS_PROBE_LIFECYCLE=1`，默认关，`Documents/dumped/lifecycle.txt`）：修复前 LOOP3 每局 `atexit=0`；timers 列表 31→62→93→124（每局 +31 从不清理）；boot 时 `top={onFire=2}`；最后一局 STOP 时 `evq=3` 残留 onStatusChanged 事件；LOOP3 就已复现 1 次 UnhandledExc trace=event + KRKR_FINISHED。
- 补丁重审：#72、#73 正确保留；#55 中性保留；#58 有与 #69 修复前同款毛病（`Type()==1` 是对象不是 null 却替换成 global），本轮不动、列为后续收窄候选；#69、#70 好处未证实，本轮不动。
- 修复 #75（`scripts/build_krkr2_ios.sh` 约 3324 行起）：撤销 #31 的 `TVPAtExitInfos->clear()`，保留注册表让 teardown 每局正常跑，带锚点校验和 Verified 输出（`Verified DSH-PATCH-31 (at-exit registry reset -- clear() REVERTED by DSH-PATCH-75, registry kept)`）。重编日志 `/Volumes/Build/krkr2-rebuild-20261211-8.log` 含 `[krkr2] SUCCESS`；Vendor framework MD5 2a67a6ad，tarball SHA-256 8bdd913a；.app 内嵌 krkr2 MD5 5b85d746（codesign 后不同属正常）。
- 验证（2026-12-11 15:23–15:35 CST，iPhone 17 模拟器，证据本地 `~/workspace/fulltest-krkr75/`）：SELFTEST 五引擎 5/5 `dlopen=ok abi=true`；A1 `open() OK`、ip741 命中 26；LOOP5（6 会话）ip741 命中 156=6×26，`open() FAILED` 0、UnhandledExc 0、KRKR_FINISHED 0、无 startup_error，末局截图为标题画面（菜单完整、无“游戏已结束”弹窗），进程保持运行；LOOP1 ip741 命中 52、无异常；lifecycle 逐局 `atexit=23(prep=9 shut=6 rel=5 clean=3)` 非空、timers 恒为 list=31 不再累积、STOP 时 evq=0/top={}。TEXT：AUTO_SCRIPT 整体加引号后 5 次点击全执行（此前分号未引号只跑 1 次），点按进标题画面、菜单文字清晰；点 はじめから 坐标 (0.845,0.43) 后内存 307→514MB，但最终截图仍是标题画面，对话文本框未拍到，如实记未达成。残留复查：`LILAS_PROBE_NULLREAD=1` 下 readfail 仍 1 行 `hr=-1001 member=ShortCutInitialPadKeyMap ip=2 ty=1`，不阻断 open，本轮不修。
- 仍待：真机测试（reentrant 保持 false 直到真机通过）、A3 存档/A4 菜单/A5 视频/A7 分辨率手动项、#58 收窄候选、对话文本框截图。

### 15.12 真机 IPA 0.2.3 (14)（2026-12-11 下午，Muse 在 VM 上构建）

- 版本 bump：`ios/project.yml` 的 MARKETING_VERSION 0.2.2→0.2.3、CURRENT_PROJECT_VERSION 13→14；包内 CFBundleShortVersionString=0.2.3、CFBundleVersion=14 已核实。
- krkr2 真机 arm64 用当前脚本（含 #72/#73/#74/#75）重编：日志 `/Volumes/Build/krkr2-device-20261211.log` 含 Verified #72/#73/#74 与 #31 clear REVERTED by #75、SUCCESS；Vendor framework MD5 18b4df50，tarball `krkr2-ios-arm64.tar.gz` SHA-256 d56a84df。其余四引擎（siglus/ethornell/rfvp/sena）用 ds 主工作树现成的 arm64 真机框架只读复制，未改主工作树。
- IPA：`LilaSGal-0.2.3-unsigned.ipa`，88,107,905 字节，SHA-256 85acaf05ba9d4e483baa9cddf58bcb615046fe1fffc9183ef51c3e13f9708753；Payload 内主二进制与五引擎均为 arm64，codesign --verify --strict --deep 通过（ad-hoc 签名，未签名包需侧载重签）。内嵌 krkr2 MD5 5595a1b8（codesign 后与 Vendor 版不同属正常）。旧 0.2.2 IPA 未动。真机测试待 Yi 进行。

### 15.13 真机重进闪退 #76 + IPA 0.2.4 (15)（2026-12-11 下午，Muse 读源码定位+VM 验证）

- 真机证据（Yi 2026-12-11 16:03 CST，iPhone iOS 26.7.1，0.2.3 (14)，游戏《天使纷扰》，非模拟器 CafeStella）：两种退出都再进闪退——①右上角宿主菜单退出 → 再进 SIGSEGV；②游戏内「退出游戏」→ `KRKR_FINISHED exit_code=0` → 宿主弹「游戏已结束/返回游戏库」→ 返回再进同样 SIGSEGV。日志上一局 stop/close/evict 都正常，新一局 startup 后刷成百上千条 `KAGMenuItem.finalize` 异常转储（menus.tjs finalize ip=10，global 为 nil）后崩。栈：`TJSGetExceptionObject <- ExecuteCodeInTryBlock <- ExecuteCode <- ... <- tTJSCustomObject::Finalize <- Invalidate <- tTJSNI_BaseMenuItem::Invalidate`（嵌套）`<- BeforeDestruction <- Release <- WindowMenuProperty::PropGet`（新一局建菜单读 Window.menu 释放旧菜单树）。
- 机制（读源码确认）：#73 的 catch 只接得住抛出来的异常。若抛错点在带异常变量的 try 块内（exobjreg != 0），`ExecuteCodeInTryBlock` 先调 `TJSGetExceptionObject` 构造 Exception 对象；该函数 `global = tjs->GetGlobalNoAddRef()` 后**无空检查**直接 `global->PropGet(...)`，死会话 Global 已在 stop 释放 → 空指针解引用 SIGSEGV，catch 来不及。模拟器 CafeStella 的 finalize 帧没有带异常变量的 try 块，所以 237~1185 次都只抛 C++ 异常被 #73 接住、LOOP5 通过；《天使纷扰》finalize 路径有 try 块，真机崩在构造异常对象里。对象本身无 owner TJS 指针；finalize 成员是闭包，其 Object 是 `tTJSInterCodeContext`，`GetBlock()->GetTJS()->GetGlobalNoAddRef()==nullptr` 即死会话（类实例化时 ExecuteAsFunction(dsp) 把方法赋为实例成员，Find 能定位）。
- 修复 #76（`scripts/build_krkr2_ios.sh`，#73 之后，两处双保险，#73 catch 保留）：A. `tjsObject.cpp` 的 `tTJSCustomObject::Finalize()`——finalize 闭包属于死会话时直接跳过脚本 finalize，只跑原生 Invalidate/DeleteAllMembers（死 finalizer 本来什么都做不了，还消掉异常转储刷屏；原生 finalize 不受影响）；B. `tjsError.cpp` 的 `TJSGetExceptionObject`——global 为 null 时抛可捕获的 `eTJSError(TJSExceptionNotFound)`（与原有 PropGet 失败路径一致），不再解引用空指针，覆盖事件派发等其他死会话脚本路径。锚点校验 + Verified 输出齐全，本地干跑 + 幂等验证通过；首编一处类型错误（`finalize_name.GetHint()` 返回 `tjs_uint32*`）已修正。
- 宿主 UX（Yi 明确预期）：`PlayerContainerView.swift` 新增 phase onChange——`.finished`（引擎干净结束/打开取消/stop 完成）直接 dismiss 回游戏库主页，不再停「游戏已结束」卡片；异常仍走 `.failed` 卡片；dismiss 后 onDisappear 不保活、走 stop() 收尾，与原点按钮路径一致；模拟器 SIM-LOOP 用环境变量守卫不打断连续重进测试。卡片保留兜底。
- 模拟器验证（2026-12-11 16:15–16:22 CST，证据本地 `~/workspace/fulltest-krkr76/`）：krkr2 模拟器重编 SUCCESS（Verified #72/#73/#76/#74），Vendor MD5 d36487fc，tarball SHA 52d96a61；.app 版本 0.2.4 (15)。SELFTEST 五引擎 5/5；A1 open OK、ip741=26；LOOP5（6 会话）ip741=156、FAILED/UnhandledExc/KRKR_FINISHED/startup_error 全 0、timers 恒 31、atexit=23、STOP evq=0；LOOP1 ip741=52。**finalize 异常转储 80→0**（修复前 LOOP1/LOOP5 日志各 80 条，截断上限；修复后 0 条），证明死会话 finalizer 已被跳过。
- IPA 0.2.4 (15)：版本 bump `ios/project.yml` 0.2.3→0.2.4、14→15；krkr2 真机 arm64 重编（日志 `/Volumes/Build/krkr2-device76-20261211.log`，Verified #72/#73/#76/#74 + SUCCESS），Vendor MD5 0f2c6cdb，tarball SHA 362e5df5；其余四引擎沿用现成 arm64 框架。`LilaSGal-0.2.4-unsigned.ipa` 88,106,743 字节，SHA-256 5848e34e7d6cb980a0f3564d4d8fdd902ade3fb447e0b560f6af68fc9bcb4b3a；Payload 174 条目/147 文件（与 0.2.3 一致），主二进制与五引擎均 arm64，包内版本 0.2.4/15、Bundle ID com.lilasgal.app，codesign --verify --strict --deep 通过（ad-hoc，未签名需侧载重签）；内嵌 krkr2 MD5 52b3c048（codesign 后不同属正常）。旧 0.2.3/0.2.2 包未动。
- 仍待：Yi 真机复测（模拟器无《天使纷扰》，无法原样复现；真机确认前不要宣称已修好，reentrant 保持 false）；A3/A4/A5/A7 手动项；#58 收窄候选；ShortCutInitialPadKeyMap 残留。

### 15.14 退出弹窗闪现修复 + krkr reentrant=true + ONS 进列表（2026-12-11 下午，Muse）

- Yi standing 规则（2026-12-11 16:44）：本项目每次改动都要写进本文件，只记关键点。
- 0.2.4 (15) 真机复测通过：重进不再闪退（#76 生效）。残留小 bug：游戏内「退出游戏」时「游戏已结束」弹窗闪现一小会，宿主右上角按钮退出不闪。原因：phase 变 .finished 的同一帧 overlay 先渲染卡片、onChange 的 dismiss 后到。修复（`PlayerContainerView.swift`）：.finished 不再渲染卡片（EmptyView），只等 onChange dismiss 回游戏库；仅 SIM-LOOP 测试保留卡片兜底；异常 .failed 卡片不变。模拟器回归与真机确认待 VM 构建后进行（本节写作时 VM 密码未随任务下发，未能登录 VM 验证/出包）。
- krkr 收尾：`engines/manifest.json` krkr `reentrant` false→true。理由：模拟器 LOOP5（6 会话）通过 + Yi 真机 0.2.4《天使纷扰》两种退出后重进均不再闪退，同进程 stop()+start() 已可靠。
- ONS 进引擎列表：`EngineRegistry` 新增 ONS 条目（framework LilaONS，detector id `onscripter` 与 manifest id `ons` 都映射），设置页未内置引擎统一标「开发中」（原文「规划中」）；框架未编成前 isInstalled=false 如实显示，内置后自动变「已内置就绪」。manifest ons `enabled` 仍 false。
- ONS 构建推进：`scripts/build_ons_ios.sh` phase 3 由 TODO 改为真实构建路径——走上游 libretro 端口 SDL 桩驱动（deps 子模块静态编入），新增 `engines/ons/shim/lilaons_engine_entry.cpp`（lilaons_run_engine 替代 onscripter_main 的 main，照 libretro.cpp 全局定义，setVideoOff + openScript/init/executeLabel）；依赖门槛（Darwin/cmake/deps 子模块）不满足 exit 2 并列明缺项。本地 Linux 实测：phase 0-2 正常、phase 3 按预期 exit 2（需 macOS）。未在 VM 上编译验证：deps 子模块未初始化且 VM 直连 GitHub 此前被 reset，帧/输入与 shim 接线（lilaons_host.h）未完成——即使编出 framework 也只证明链接与 ABI 导出，不能宣称能玩。
- detector：ONS 规则已有（0.txt/nscript.dat/nscr_sec.dat 80 分），`cargo test -p lilas-core onscripter` 5/5 通过；合成最小 ONS 游戏（0.txt）已备，待框架编成后冒烟。
- 版本 bump 0.2.5 (16)（ios/project.yml）；IPA 待 VM 可用后构建（含弹窗修复 + reentrant + ONS 列表条目，ONS 框架未编成则不内置、列表标开发中）。

### 15.15 ONS 接通可玩 + 0.2.5 模拟器回归（2026-12-11 傍晚，Muse 在 VM 上验证）
- 0.2.5 模拟器回归（96991e8 同步 VM）：SELFTEST 5/5、A1 open OK、LOOP5 6/6（ip741=156、FAILED/UnhandledExc/FINISHED 0、timers 恒 31、atexit=23）；设置页 ONS 条目截图未取得（无打开设置页的 SIM hook），代码级 isInstalled 随框架内置自动变「已内置就绪」；干净退出无闪现为代码级论证，未自动验证。
- ONS 架构定版：shim 作 libretro 前端（上游 Onscripter-Yuri c8d053c1 libretro 端口 + SDL 桩驱动 + deps 静态链接）；XRGB8888=BGRA8 直传；Touch 绝对坐标；音频 phase 1 null sink（无声，待接宿主音频）。
- 关键修复（详见 engines/ons/MODIFICATIONS.md）：exit()→lilaons_exit 抛异常+game_main catch；SDL_SetMainReady；SDL iOS 平台桩（IsIPad/OpenFP/JoystickDriver 全槽 no-op）；SDL_config Linux 宏 undef；lua os.execute 桩；SDL_IMAGE_USE_COMMON_BACKEND；audio_run 初始化竞态守卫；AudioClose join 线程。
- 验证：模拟器合成 GBK 游戏画面/中文文字/3 次点击推进/end 干净回库、同进程 stop+restart 重进通过；真 NScripter 游戏（Yi 提供，710MB）detector 识别 onscripter、1024x768 标题画面、START 进对话、点击推进文字通过。模拟器竖屏下画面旋转 90°（宿主要求横屏、模拟器 VC 仅竖屏），真机横屏待 Yi 验证。
- manifest ons enabled=true、reentrant=true（模拟器同进程重进验证；真机待测）；commit 仍 PENDING（fork 未建，源码=pin 上游+构建脚本补丁）。真机 arm64 LilaONS.framework 已编成（仅导出 _shinki_emu_query，含 GPL/NOTICE/MODIFICATIONS）。
- IPA 0.2.5 (16)：LilaSGal-0.2.5-unsigned.ipa，89,412,607 字节，SHA-256 debe75c0d1b939df323579347757555cf135e687f9e31537864342c109f1db5b；含六引擎 arm64（krkr2 #76 版 + LilaONS 新内置，包内 GPL/NOTICE/MODIFICATIONS），ad-hoc 签名（侧载需重签）；旧包未动。待 Yi 真机测：ONS 横屏方向、真游戏对话/存读档、重进、弹窗闪现是否消失。

### 15.16 今日总结（2026-12-11 收尾，Muse 自检+文档）

- krkr2 重进全链已修复并验证：三层根因——#69 条件太宽误伤真 Array（#72 收窄）、#31 每局清空 at-exit 注册表致 teardown 不跑/孤儿累积（#75 撤销 clear，#74 诊断证 timers 31→124、修复后恒 31）、死会话 finalizer 在构造异常对象时踩空（#76 跳过死 finalizer + TJSGetExceptionObject 空守卫，#73 catch 保留）。宿主干净退出直接回库、弹窗闪现已修、krkr reentrant=true。证据：模拟器 LOOP5 6/6、Yi 真机 0.2.4《天使纷扰》重进/存档/对话正常。详见 docs/OPEN-ISSUE-KRKR2-REENTRY.md §7。
- ONS 已接通可玩：libretro 前端 shim + Onscripter-Yuri @c8d053c1，合成 GBK 游戏与真游戏《妹调教日记》模拟器冒烟通过（渲染/点击/文字/重进）；manifest ons enabled=true、reentrant=true、commit 仍 PENDING（fork 未建）。缺口：ONS 无声音（null sink）、真机横屏待 Yi 验证、存读档未测。
- 版本：0.2.3 (14) → 0.2.4 (15) → 0.2.5 (16) 三包已交付；0.2.5（含六引擎）待 Yi 一起测 ONS + 弹窗闪现。
- 后续待办：ONS 音频接宿主、ONS 真机横屏/存读档确认、krkr A4 菜单/A5 视频/A7 分辨率、#58 收窄、ShortCutInitialPadKeyMap ip=2 残留、其他引擎（siglus/ethornell/fvp/softpal）真游戏验收、LilaONS fork 建立后 pin commit。
- 收尾自检（本地）：与远程 47c583c diff 0；cargo test -p lilas-core 35+1 全过；scripts/*.sh bash -n 全过；manifest JSON 合法，krkr/ons 字段与实际一致；project.yml 0.2.5 (16)。文档同步：OPEN-ISSUE 标已解决、TEST-GAMES 补两款真游戏、ENGINE-ACCEPTANCE 更新 krkr 5/8 与 ONS 模拟器冒烟、ONS-PLAN 与 engines/ons/README 更新实施状态。

### 15.17 ONS 音频接通 + 调试日志补齐 + IPA 0.2.6 (17)（2026-12-11 晚，Muse 在 VM 上验证）

- 起因：Yi 真机测 0.2.5，ONS 画面正常、没声音，并问 ONS 是否没加 debug（进游戏不像 krkr 有日志跳）。
- 音频接法（shim 内完成，不改 Shinki ABI、不改 Swift）：上游 SDL_mixer 已把 BGM/语音/SE 混成 44100Hz s16 交织立体声，每 retro_run() 735 帧送 `frontend_audio_batch()`，此前 null sink 丢弃。现 shim 内 1 秒环形缓冲（frontend 线程生产、AudioQueue 回调消费，互斥保护，溢出丢最旧）+ AudioQueue 4×2048 帧输出；欠载填静音；pause 时 AudioQueuePause+flush、resume 重启、unload/close 时 stop/dispose+flush，重进新建队列。stop 时先置 stopping 标志，AudioQueueStop 退回的 buffer 不再 re-enqueue/不计渲染，并等在途回调结束再释放会话（修复 unload 时 enqueue_errors=4）。
- 调试日志：shim 经 Shinki diagnostics sink 输出 `[INFO][ons] SHINKI_EMU_ONS_*` 进宿主 `last_launch.log`（与 krkr 同通道），覆盖 initialize/open、脚本与 .nsa/.sar 资源包清单（个数/总字节/名字）、retro_init/load、首帧、首个输入、音频 start/首批/每 300 批统计（约 5 秒一行：接收帧、非零占比、peak、渲染帧/非零采样、underrun/dropped/enqueue_errors、queue_running）、pause/resume、unload/finished/close；上游 libretro log 镜像为 `SHINKI_EMU_ONS_UPSTREAM`。
- 模拟器验证（iPhone 17 模拟器，真游戏《妹调教日记》，证据本地 `~/workspace/ons-audio-ev/` 与 `~/workspace/ons-audio-loop-ev/`）：标题画面→START→对话推进文字正常；音频首批 735 帧，标题期静音（nonzero 0%），进对话后 batches=2100 时 received_frames=1543500、nonzero_ratio=57.38%、peak=12800、rendered_frames=1648640、rendered_nonzero_samples=1768531、dropped=0、enqueue_errors=0、queue_running=1。模拟器听不到声音，以上数据证明链路通；underrun 含启动静音填充与模拟器生产帧率低于实时，真机实际听感待 Yi 确认。
- 重进：同进程 stop+restart 后第二会话 open OK、首帧 1024x768、音频队列新建并持续统计，FAILED/CRASH 0，unload 时 enqueue_errors=0。
- 回归（0.2.6 模拟器）：SELFTEST 六引擎 6/6 `dlopen=ok abi=true`（含 onscripter/LilaONS）；krkr A1 open OK、ip741=26；LOOP5 6 会话 ip741=156、FAILED/UnhandledExc/KRKR_FINISHED/startup_error/异常转储全 0、timers 恒 31、atexit=23、STOP evq=0。
- IPA 0.2.6 (17)：`LilaSGal-0.2.6-unsigned.ipa`，89,423,165 字节，SHA-256 58e316080a89255606000aaf924212484ab500530d7855b54be1219ddf61c3ab；LilaONS 真机 arm64 带音频重编（仅导出 `_shinki_emu_query`，含 GPL/NOTICE/MODIFICATIONS），六引擎与主二进制均 arm64，包内版本 0.2.6/17、Bundle ID com.lilasgal.app，codesign --verify --strict --deep 通过（ad-hoc，侧载需重签）；旧包未动。
- 仍待 Yi 真机确认：ONS 是否有声、横屏方向、存读档、重进、弹窗闪现是否消失。manifest ons commit 仍 PENDING（fork 未建）。

### 15.18 ONS 音频卡顿修复 + 日志浮层可见 + IPA 0.2.7 (18)（2026-12-11 深夜，Muse 在 VM 上验证）

- 起因：Yi 真机测 0.2.6，ONS 有声音但卡卡的，debug 日志界面上看不到。
- 卡顿根因（量化）：生产节拍系统性低于 60Hz。0.2.6 证据每 300 批统计间隔约 5.28–5.40 秒，即约 56.7 批/秒；生产约 41,600 帧/秒 vs 消费 44,100 帧/秒，每秒缺约 2,500 帧，underrun 19,273→106,610 持续增长、dropped=0，环形缓冲反复抽干塞静音。旧节拍为相对睡眠 `sleep_for(16ms - elapsed)`，定时器过冲逐帧累积追不回来。
- 音频修复（`engines/ons/shim/shinki_ons_shim.cpp`）：绝对 60Hz deadline（`sleep_until`，过冲由下一帧补偿）；落后超过一周期丢弃错过的时间、不突发补帧（上游 `SDL_libretro_ProduceAudio()` 忽略 `SDL_AudioStreamGet` 返回字节数恒送 735 帧，补帧会重播陈旧音频）；预缓冲攒满 8192 帧（约 186ms）才出声、跌破 1024 帧重新攒水位；AudioQueue 改 6×1024 帧。AUDIO_STATS 新增 buffered_frames/primed/prime_silence_frames/pump_runs/pump_avg_us/pump_max_us/pump_late_frames。
- 日志可见修复：日志一直在 last_launch.log 与实时 feed，问题是 UI 日志卡片 phase 变 running 后立刻消失，ONS open() 立即返回、日志行还没到。改：running 后保留最近 6 行日志浮层 4 秒（不拦截触摸，krkr/ONS 同界面）；日志查看页打开期间每秒自动刷新。模拟器截图证据本地 `~/workspace/ons027-ev/shot-log3.png`（游戏运行中浮层日志行可见）。
- 模拟器验证（真游戏《妹调教日记》约 2 分钟，证据 `~/workspace/ons027-ev/`）：每 300 批统计间隔恰 5.000 秒（60.0 批/秒）；batches=7200 时 nonzero_ratio=86.48%、peak=12800、underrun_frames=0（全程为 0，修复前同点约 106,610）、dropped=0、enqueue_errors=0、queue_running=1、buffered 约 8.2k–9.5k 帧。标题→对话→点击推进正常。模拟器听不到声音，真机听感待 Yi 确认。
- 重进：同进程 stop+restart 第二会话 open OK、首帧 1024x768、音频队列新建统计 underrun=0，FAILED/CRASH 0。
- 回归（0.2.7 模拟器）：SELFTEST 六引擎 6/6；krkr A1 open OK ip741=26；LOOP5 6 会话 ip741=156、FAILED/UnhandledExc/KRKR_FINISHED/startup_error/异常转储全 0、timers 恒 31、atexit=23、STOP evq=0。
- IPA 0.2.7 (18)：`LilaSGal-0.2.7-unsigned.ipa`，89,430,540 字节，SHA-256 009ad16b6d5adbc731d88bd213c48e581c482f6ada08797677eaba8b705532de；六引擎与主二进制均 arm64，包内版本 0.2.7/18、Bundle ID com.lilasgal.app，codesign --verify --strict --deep 通过（ad-hoc，侧载需重签）；旧包未动。注：VM 重启后 Metal Toolchain 组件丢失，xcodebuild -downloadComponent MetalToolchain 重下后构建成功。
- 仍待 Yi 真机确认：ONS 声音是否还卡、日志浮层是否可见、横屏/存读档/重进、krkr 弹窗闪现。manifest ons commit 仍 PENDING（fork 未建）。

### 15.19 Yi 的 UI 想法：CD 光盘视觉为核心（2026-12-11 深夜，Muse 记录，未改代码）

- Yi 原话要点（2026-12-11 23:46 CST，重点）：①启动器首页布局与市面太雷同，要有自己的辨识度，Yi 自认想不出新布局、请 Muse 提构想；②**CD 光盘样式是核心视觉、很重要**——Yi 特别喜欢 CD 专辑，galgame 有实体盘，封面搜索出来合成 CD 盘面，要做好看；③Liquid Glass 玻璃效果多一点且统一，现在有些有有些没有。
- 设计文档：`docs/UI-DESIGN-CD.md`（Yi 原文引用 + 提炼三点；Muse 首页构想 A CD 架/唱片墙、B 唱机模式、C 音乐 App 式，推荐 A+B 混合：顶部唱机放最近游玩、下方 CD 架陈列全部；CD 合成规格提案：Bangumi/VNDB 封面或程序化封面兜底、圆形盘面印刷+银圈+彩虹衍射光泽+中心透明环轴孔、jewel case 与书脊、状态表现、合成图缓存性能；Liquid Glass 统一清单：悬浮/操作层上玻璃、内容/阅读层不上、回退一致性）。构想均为提案、待 Yi 拍板，不是已定方案。
- 与 UI 审查报告（2026-12-11 晚，本地 `~/workspace/your_files/LilaSGal-UI审查报告.md`）的关系：可用性硬伤先行，CD 视觉不冲突；推进顺序为先修不依赖拍板的 P0、Yi 拍板构想与审查 A/B/C、先打磨单张盘面合成、再换首页形态并统一玻璃、最后补无障碍欠账。
- 待 Yi 拍板：首页构想 A/B/C/A+B、点盘/点盒语义（审查 A）、Hero/唱机高度（审查 B）、播放器菜单钮自动半透明（审查 C）、CD 状态表现（未拆封条/通关贴纸）要不要。
- 标注约定重申：UI 原为 Neon 负责，Muse 改动保留原代码注释 + `[Muse 日期]` + 原因。

### 15.20 CD 首页原型 A+B 已实施（2026-12-11 深夜，Yi 拍板「按推荐的来先试试，做好备份可以回退」）

- **备份与回退**：动手前在远程头 `9986437` 打备份分支 **`backup/pre-cd-ui-20261211`** 并推送确认存在。回退方法：切回该分支（`git checkout backup/pre-cd-ui-20261211`）或 revert 本轮提交（`179a8f6` 起）；Neon 原 Hero/海报卡代码保留未删、原文注释在旁，切回调用即可恢复旧首页。
- **原型范围**：新文件 `ios/LilaSGal/UI/CDDiscView.swift`（[Muse 2026-12-11] 标注）——CD 盘面组件（封面圆形印刷+银圈+彩虹衍射光泽+中心透明环轴孔+分档缓存、Reduce Motion 停转）、jewel case（书脊+盒面反光，点选盘滑出）、唱机（转盘+旋转盘面+唱臂+玻璃播放钮）。首页 A+B：顶部唱机左右滑切换最近游玩、下方 CD 架网格；点盒只选中，启动/详情走明确玻璃按钮（防误触）。Liquid Glass 操作层统一（唱机面板/播放钮/选中操作/筛选/Toast 经现有 lilasGlass 封装）。顺带修：底部留白 44→120（Tab 遮挡）、设置页零 GPL 文案、空状态 23 引擎文案。版本 0.2.8 (19)。
- **验证**：VM 模拟器编译运行，首页截图 `~/workspace/cd-ui-ev/home3.png`（唱机+CD 架，星光咖啡馆封面为其 savedata 继续图、非正式封面，裁切偏躯干）；六引擎自检 6/6 dlopen=ok；krkr A1 open() OK（插件 dll 失败为已知非致命）。真机未测。
- **效果图（Yi 考完选，选定再定稿）**：`~/workspace/your_files/` 下——盘面样式对比 A 全幅印刷/B 银盘小标签/C jewel case（合成图，同封面）；首页布局 A+B 混合（模拟器真实截图）/纯 CD 架（合成）/唱机全屏沉浸（合成）。合成图已注明非真实截图。
- **待 Yi 反馈**：盘面样式 A/B/C、首页布局三选一、唱机高度、封面裁切焦点、状态表现（封条/贴纸）要不要；已知粗糙：唱臂位置/面板留白为原型值、列表模式仍是旧行样式、详情页未换盘面大图。

### 15.21 改名决定：AriaS LilaS；UI 停工交 Neon（2026-12-13，Yi 拍板，Muse 记录+审计，未执行改名）

- **UI 停工**：Yi 评价 Muse 的 CD 首页原型（0.2.8，§15.20）不好看，决定 UI 先停、以后让 Neon 做。备份分支 `backup/pre-cd-ui-20261211` 保留可回退；CD 方向与效果图留档供 Neon 参考，Muse 不再推进 UI。
- **新名字 AriaS LilaS（Yi 最终拍板）**：LilaS 是 Yi 的品牌名（法文 lilas = 丁香，与丁香紫品牌色呼应），原后缀 Gal（Galgame）Yi 觉得 low，要换。候选走过法文（Disque/Atelier/Nocturne/Rêverie 等）、日文罗马音（Kageki 歌劇/Shiori 栞/Kanade 奏 等）、音乐系（Opus/Aria）。Yi 看中 Aria（意大利语，歌剧咏叹调，接 CD 专辑情结），但不喜欢四字母本体、想加 s；在变形 Arietta（小咏叹调）/Arioso/Ariane/Arias 中先选定 Arias。随后 Yi 进一步定版写法与顺序：**AriaS LilaS**——产品名 AriaS 在前、品牌名 LilaS 在后，且 AriaS 与 LilaS 都是大写 S 收尾、两词对称（不是 LilaS Arias）。
- **改名影响审计（2026-12-13，Muse，只审计未执行）**：仓库内 `LilaSGal` 出现在 52 文件/235 行、`lilasgal` 13 文件/25 行。要点：①App 显示名 `ios/LilaSGal/Info.plist` CFBundleDisplayName=LilaSGal，改显示名零风险、已装用户无感（图标下名字变）；②**Bundle ID `com.lilasgal.app`（ios/project.yml）不要改**——改了等于全新 App，已装用户的游戏库/存档/设置不迁移；③GitHub 仓库 AsahiYi/LilaSGal 改名有自动重定向，旧链接与 clone 地址继续可用，但本地 remote/VM/文档链接需同步更新，建议与显示名改动同批；④代码内模块/目录名（ios/LilaSGal/、LilaSGalApp、bridging header、NSError domain、User-Agent）属内部名，改动面大且有构建风险，推荐保留；⑤引擎框架名（krkr2/LilaONS 等）与启动器名无关，不动；⑥IPA 文件名（scripts/build_ipa_macos.sh 的 LilaSGal-unsigned.ipa 及版本包命名）可随显示名改，纯文件名无风险；⑦域名 yililas.com 是品牌域名，与启动器后缀无关，不动；⑧文档/记忆 md 历史记录保留旧名不回改，仅新增记录用新名，README/PROJECT-BRIEF 等对外文档随改名更新。
- **推荐方案（待 Yi 确认）**：只改对外层——显示名 AriaS LilaS + IPA 文件名 + 仓库改名（可选）+ 对外文档；Bundle ID 与内部代码名全部保留。改名执行时机与仓库是否改名，待 Yi 确认后再做。
- **改名执行（2026-12-13，Yi 拍板「简单的先改、尽量都改，AriaS 为主、LilaS 品牌衬托类似 by LilaS」）**：已改对外层并推送 `7fe37a8`——显示名 CFBundleDisplayName=AriaS（图标下主名）、空状态标题 AriaS、设置页核心架构卡加署名行「AriaS by LilaS」、用户可见字样（文件 App 目录提示、面板、盘面小字、诊断日志头、封面服务 User-Agent）改 AriaS、IPA 文件名改 AriaS-<version>-unsigned.ipa（构建脚本同步）、README 改 AriaS by LilaS 为主语、PROJECT-BRIEF 顶部加改名注记、版本 bump 0.2.9 (20)。保留项：Bundle ID com.lilasgal.app（改了存档不迁移）、内部目录/模块名 ios/LilaSGal 与 LilaSGalApp、bridging header、NSError domain、App Support 数据路径 LilaSGal/...（改了丢数据）、引擎框架名、域名 yililas.com、历史文档正文。GitHub 连接器无仓库改名工具，仓库 AsahiYi/LilaSGal 改名待 Yi 在 GitHub 设置里手动改（有重定向，改后同步 remote 与文档链接；User-Agent 里仓库 URL 暂保留旧地址）。**待补**：VM 当时 SSH 连不上（proxy closed），模拟器编译/截图/自检与 0.2.9 IPA 出包未做，VM 恢复后补验证出包。
- **改名补漏（2026-12-13，Muse 复查）**：构建脚本改出 `AriaS-<version>-unsigned.ipa` 后，`.github/workflows/build-ios-ipa.yml` 仍引用旧 `out/LilaSGal-unsigned.ipa`，下一次云端构建会在上传/发 Release 步失败；已改 workflow 用 glob 解析新包名、artifact 与 Release 标题改 AriaS，README 安装说明包名同步。本地提交待推送（推送走 SSH deploy key，GitHub App 无 workflows 写权限）。

### 15.22 VM 不可用期间的本地代码推进：#77 收窄 #58 + dlclose 注释纠正（2026-12-13，Muse，未 VM 验证）

- 背景：VM SSH 连不上（proxy closed），Yi 说先改代码；UI 已停工交 Neon，本轮不动 UI 视觉。
- #77 收窄 #58（`scripts/build_krkr2_ios.sh` 新增 patch 块，#58 之后）：#58 条件 `code[2]==-2 && (Type()==1 || clo.Object==nullptr)` 中 Type()==1 是 tvtObject（真对象）不是 null，对任何 %-2 真对象都把 objthis 代理换成 global，与 #69 修复前同款过宽（#72 已修 #69）。#77 改为仅 tvtVoid（已清除）或 clo.Object==nullptr 才回退；真代理保留自身成员，全局名仍靠代理 PropGet 的 MEMBERNOTFOUND 回退解析。锚点校验+Verified 输出齐全，本地合成文件干跑与幂等验证通过；**待 VM 重编 krkr2 后 LOOP5/A1/menuread 对照 + Yi 真机复测，未验证前不宣称修好**。回退：删 #77 块重编。顺带更正 #69/#58 头部两处把 Type()==1 误述为 null 的注释（原文保留对照）。
- 宿主 dlclose 注释纠正（`ShinkiEngineSession.swift` 三处，原文保留对照）：evictAll 文档、dlclose_rc 注释、stop() 注释原称卸载 framework 可重置静态区/每局干净 dlopen；按实测更正为 dlclose 从不真卸载含 ObjC 类的 framework、static 跨会话残留、rc==0 不表示镜像卸载；重进靠 #75/#76。只改注释不改行为。
- 文档对齐：ENGINE-ACCEPTANCE/TEST-GAMES/ONS-PLAN/OPEN-ISSUE 更新至 2026-12-13 现状（AriaS 改名、0.2.6 真机有声但卡、0.2.7 修复待真机测、0.2.9 待 VM 出包、#77 待 VM 验证），验收分数不变。
- Rust 侧：cargo test -p lilas-core 35+1 全过，无明确问题，未硬改。
- 本地验证：scripts/*.sh bash -n 全过、manifest JSON 合法、git diff --check 过。待 VM：krkr2 重编验证 #77、0.2.9 编译截图出包、六引擎自检。

### 15.23 [Codex 2026-12-13] AriaS 专辑首页、#77 验证与两版交付

- Yi 授权 Codex 参与开发与独立 UI 设计。重点为摆脱雷同首页、用搜索封面合成好看的实体 CD、统一 Liquid Glass。旧预览 C 指全屏唱机，A+B 原型已否决。当前设计见 docs/UI-DESIGN-CD.md 顶部，尚待 Yi 评价。代码保留原实现和署名。
- 0.2.9 先修 SettingsView 三处注释吞括号的编译错误。#77 用构建脚本重编模拟器及 arm64，均有 Verified 和 SUCCESS。iPhone 17 模拟器《星光咖啡馆》首次 open OK 1920×1080，LOOP5 六会话 ip741 共 156 次，菜单读取 4176 次，每轮 696 次且 IP 分布与首次相同，5 次 STOP 均 atexit=23、timers=31、evq=0，最后进入游戏提示画面。未验收系统菜单、视频、分辨率及 #77 真机表现。
- 0.2.10 新增 AlbumHome 和 AlbumDisc，单盘翻页、盘缘刻字与衍射、月夜缺省图、选盘条、完整收藏搜索和筛选、右上设置与导入。SwiftUI 拖动在模拟器未换盘，改为固定区域的 UIKit 横向手势。Rust 排除 savedata 截图，迁移旧索引，自动匹配避免覆盖用户新选图。实测《星光咖啡馆》已显示正式封面。Windows 打包脚本改用独立构建目录，取消远端清空操作，补六框架检查与版本包校验，模拟器路径实跑通过。复用框架时注意来源版本，本轮 IPA 使用独立重编的 #77。
- 验证：Rust 36 单测 + 1 集成通过，新增存档预览回归用例先失败后通过。两版模拟器六框架加载与 ABI 自检通过。0.2.10 检查浅色、深色和空库截图。XCUITest 实跑左滑、右滑返回、收藏搜索 krkr、下滑关闭、详情与设置通过。真机、iPad、ONS 音频听感及日志仍待 Yi 测。ONS fork 仍 PENDING。游戏资源和截图仅留本地。
- 两包均为 AriaS、com.lilasgal.app、主程序和六框架 arm64，ad-hoc 校验通过，侧载需重签。0.2.9 (20) AriaS-0.2.9-unsigned.ipa 89,482,588 字节，SHA-256 049b9b61e5244ce647fdc2466f456ae315d9f4e7799d13077c423b0b2e76f576。0.2.10 (21) AriaS-0.2.10-unsigned.ipa 89,515,847 字节，SHA-256 81191a7e60fa558d4e7167c6d87dcf095b268c04257836e371568eab94036315。

### 15.24 [Codex 2026-12-14] AriaS 0.2.11 (22) 退出方向、启动日志和 CD 首页

- Yi 真机反馈 ONS 已正常，退出后首页卡横屏，ONS 与 krkr 启动会显示调试文本。旧版模拟器复现回竖后约 0.12 秒又横屏。排查发现游戏时长更新时，旧绑定可能重新呈现播放器，实测出现 close 后再 open 并保活。现先关菜单再退出，同步清空游戏绑定，由全屏宿主处理方向，去掉多处延迟横屏重试。手动退出不保活，统一在 onDisappear 停引擎并释放目录授权。模拟器自动启动限冷启一次。
- 移除加载卡片日志和运行后 4 秒浮层及每行日志的主线程推送。保留文件、崩溃诊断、主动查看与导出。详情启动改为等待关闭回调。清理无入口的 Hero、唱机、CD 架及专用缓存，旧实现可查 593eeae。未改上游引擎、存档路径或 Bundle ID。
- Yi 要求缩小遮挡、增加 Liquid Glass、改善切换与高刷。盘心缩小，方图偏左印刷配署名色带，浅深色截图中原挡脸样例已露出双眼和嘴。增加玻璃编号和收藏栏，相邻盘预读、跟手倾转、按速度吸附，开启高刷新率支持。设计与裁切局限见 docs/UI-DESIGN-CD.md。
- iPhone 17 模拟器 iOS 26.5 六框架 dlopen 与 ABI 通过。新增独立 XCUITest 工程，预装应用并导入本地测试游戏后执行 bash ios/Smoke/run.sh。收藏启动《星光咖啡馆》《妹调教日记》均为 874×402，菜单退出后 402×874，未检出启动日志文本，两次分别 open=1、close=1、exit=1、keep=0。左右切换、搜索、详情与设置通过。启动期间测试工具记录有短暂方向切换，真机显示、实际帧率、游戏内自行退出与 iPad 未验证。
- AriaS-0.2.11-unsigned.ipa 共 89,437,670 字节，SHA-256 683379bed3639e591f68524ac57918e29932105fc94210ce12ca8ab474917900。主程序与六框架 arm64，ad-hoc 严格签名及 ZIP 校验通过，侧载需重签。临时局域网单包下载已在电脑端完整回读校验，手机端未测。游戏、截图、IPA、临时下载地址均不入库。

### 15.25 [Codex 2026-12-14] CMVS 第一步，天津罪 v1.03

- 选择 Shinki v3 + cmvs-rs 7887d98425ad15e22f993111d293fbc7a41ab54c 自带 Apple 桥。仅在 git archive 构建副本打补丁，标题增加精确 [ver.1.03] 匹配，保留已安装启动脚本。Mac 独立目录转换实测 88 条脚本记录、114 张图、6 部 CMV 首中尾帧解码。新旧 start.ps3 入口 0，代码长度 4778，两处 update.cpz 路径均在，窗口标题已变中文。
- update.cpz 还有五个优先脚本，intcode 是 ASCII 更新版，另四个与汉化同名。手机端还要处理覆盖顺序。离线转换通过不代表手机运行通过。原游戏只读，测试、缓存、截图不入库。

### 15.26 [Codex 2026-12-14] 0.2.12 (23) 第七引擎 CMVS 接入

- 新增 LilaCMVS.framework，沿用 Shinki ABI v3、dlopen、CPU RGBA8 和宿主生命周期。独立播放器、串行输入、不可变帧租约、iOS 原生音频。修正右键为 3、中键为 2，补滚轮脉冲、按键取消和暂停期间退出唤醒。构建及回退见 engines/cmvs/README.md 和 scripts/build_cmvs_ios.sh。上游只修改临时归档副本。模拟器和设备均只导出 _shinki_emu_query，附带许可证与 Noto Sans CJK SC 2.004 字体，解决系统字体解析和“鸡”缺字。
- 天津罪按 script.cpz 和 start.ps3 头识别，实测 100 分、stage 1。整合版按哈希校验，保留 v1.03 两处 update.cpz 挂载与更新版 intcode，intproc、omake、sn2504、sn4014n 使用汉化代码与对应文本。优先读取 Pk 的字幕视频和同文件音轨。游戏目录只读。导入要带根目录的 amatsutsumi.ico 等资源，缺失会触发 0x208f 错误。未知整合补丁版本不保证支持。
- Library/Caches/AriaS/CMVS/<UUID> 独立转换缓存，发布前检查 114 张 PB3、start.ps3、script.cpz。Release 模拟器清缓存重建后 556 MiB，和首轮结果逐文件比较一致。冷启 open 约 21 秒，缓存命中约 1 至 3 秒。存档与偏好在 Library/Application Support/AriaS/CMVS/<UUID>，重导入更换 UUID 会改变存档目录。存档备注沿用默认值。

### 15.27 [Codex 2026-12-14] CMVS 模拟器验收和回归

- iPhone 17 模拟器 iOS 26.5 显示 1280×720 RGBA8、stride 5120，中文标题、从头开始、剧情、对白正常。游戏内 001 槽保存并重启读回相同对白，save000.dat 222008 字节。开发期 200 次推进记录 24 次语音、3 次 BGM、4 次 SE 与非零 PCM，c1.cmv 显示字幕。标题闲置自动播放 Pk/op.cmv，记录电影音轨恢复到标题 BGM 约 122 秒，已核对返回标题。Mac 单独逐帧解码 OP 2907 帧、OP2 3191 帧通过，OP2 未验剧情触发。
- 移出临时音频、输入和点击探针，用正式脚本重新编译两端，无 TEST-AUDIO、TEST-VIDEO 或 trace.txt 标记。Debug 和 Release 模拟器同进程重入各一次，首局 close OK，第二局重新输出非黑帧。模拟器自检改为实际协商 ABI v3 并检查打开、出帧和关闭入口，七个框架全部通过，自检和强制重扫只编入模拟器。
- Rust 37 单测、1 集成通过。Debug 与 Release 模拟器各跑一次 CMVS_SMOKE=1 bash ios/Smoke/run.sh，天津罪、星光咖啡馆、妹调教日记均从 874×402 退回 402×874，每局 open=1、close=1、exit=1、keep=0，未检出启动日志浮层。首页换盘、搜索、详情及设置通过。siglus、ethornell、fvp、softpal 本轮只验加载和 ABI，未跑真游戏。真机性能、音画同步、存读档、长时间重入和游戏内自行退出待 Yi 验收。未跑五结局。

### 15.28 [Codex 2026-12-14] AriaS 0.2.12 (23) 交付

- 代码 64f7955 已先推送工作分支，再在 Mac 构建设备 Release。无探针 Release 模拟器 PID 85607 同进程重入后，从中文标题闲置进入带中文字幕的 OP，复查影片中段、片尾和播完回标题画面。
- out/AriaS-0.2.12-unsigned.ipa，106,667,203 字节，SHA-256 741f4c77c63c551bf9b69d89531ebf9862f7d42677540af962ed903b5ccc503d。Bundle ID 仍为 com.lilasgal.app。解包验证 ZIP、ad-hoc 严格签名、主程序及七框架 arm64、字体和授权文件，原六框架主二进制和 0.2.11 逐一相同。侧载需重签。Windows 副本与本机局域网链接完整回读哈希一致，手机端下载与运行待验。原游戏、缓存、探针、截图、IPA 和临时地址均未提交。

### 15.29 [Codex + Neon 2026-12-14] AriaS 0.2.13 (24) 交付

- Codex 完成 0.2.13 (24) 代码与模拟器验证：CMVS 统一 `c.root.canonicalize()`（消除 iOS `/var` 与 `/private/var` 差异）并兼容移动版《天津罪》缺失可选图标 `amatsutsumi.ico`（返回 0x4004）；新增 `FloatingMenuButton.swift`，游玩菜单钮升级为可自由拖动悬浮球（静置 3 秒自动半透明，支持在设置页调整操作/静置不透明度与复位，释放右上角游戏触控区）；诊断日志默认关闭（仅主动开启时记录与展示，关闭时恢复原信号处理器），精简设置页并取消自动点击普通提示弹窗；微调 CD 专辑首页浅/深色细节并补齐 XCUITest 用例。模拟器与真机 `arm64` 版 `LilaCMVS.framework` 均重编，Rust 单测与 iPhone 17 模拟器 XCUITest 冒烟（`testAlbum`）及静默日志校验通过。
- Neon 接手完成真机 Release 打包、深度验包与分支提交：基于 13/13 文件 MD5 一致的同版源码与重编 `LilaCMVS.framework` 构建 `out/AriaS-0.2.13-unsigned.ipa`，106,752,670 字节，SHA-256 `555c2a5394a5db1f4a31541bb7efb2ff762e92cbe9acfe41a8d8d3e7a0cfb403`。解包校验 ZIP、`Info.plist`（AriaS / `com.lilasgal.app` / `0.2.13 (24)` / MinimumOSVersion 17.0）、ad-hoc 严格签名、主程序含 `FloatingMenuButton` 符号、七框架全 `arm64` 及 ONS/CMVS 授权与字体文件齐全；对比 0.2.12 确认其余六框架二进制逐字节相同、仅 `LilaCMVS` 更新为 `469591051cf4…`。侧载需重签，真机实测待 Yi 验收。原游戏、缓存、截图、IPA 与临时地址均未提交。

### 15.30 [小染 2026-12-16] AriaS 0.3.0 (30)：开屏末尾闪烁根治、三态图标合入、全量自检

- 开屏末尾闪烁根治（`ios/LilaSGal/UI/LilaSBrandIntroView.swift` 重构）：移除 0.2.17/0.2.18 的「纯色幕布 + SwiftUI if/else 拆装 MTKView」两层结构，改为单一 UIKit 容器 `BrandIntroStageViewController` 承载 backdrop + MTKView + SwiftUI FX Canvas；动画到 1.94s 冻结时钟并暂停 MTKView，对整个容器做一次 CoreAnimation `UIView.animate` alpha 1→0（0.42s）淡出，直接露出游戏库，淡出完成后才移除视图。无结构切换、无纯色幕布、无可见 Metal 拆装；着色器同步去掉 `stageAlpha`（uniform 12→8 float）。预览（设置页）路径与 `holdExtra` 保持不变。
- 图标：合入 `AppIcon.appiconset` 三态 1024×1024（Light / Dark / Tinted，RGB 无 Alpha + Contents.json 三态清单），`Assets.car` 5.47 MB，IPA Info.plist `CFBundleIconName=AppIcon`，并生成 60x60@2x / 76x76@2x 回落图。
- 版本 0.3.0 (30)：`ios/project.yml` MARKETING_VERSION / CURRENT_PROJECT_VERSION 同步；模拟器 Debug 编译通过；Rust `cargo test -p lilas-core` 40 单测 + 1 集成全过；模拟器引擎自检 8/8（krkr / artemis / siglus / ethornell / fvp / softpal / cmvs / onscripter；crysirror 在模拟器未内置属预期）。
- 真机包：`out/AriaS-0.3.0-unsigned.ipa`，212,908,355 字节，SHA-256 `d9a0f69936d95cbe4f81abe59f7005815decc79ec3987549d119c0aab03c77fc`；Bundle ID `com.lilasgal.app`，arm64，9 个 framework（含 crysirror），ad-hoc 严格签名校验通过。侧载需重签；真机（尤其开屏末尾是否还闪）待 Yi 验收。
### 15.31 [小染 2026-12-16] 0.3.0 (31)：按真机录屏逐帧分析后的第二版开屏闪修复

- 真机录屏逐帧分析（`QQ视频20261216220746.mp4`，588×1280、约 58.5fps、785 帧、13.42s；AVFoundation 逐帧解出）：亮色启动段 3.3–5.4s（f190–f317）、暗色启动段 10.0–12.5s（f589–f735）。两段退场淡出（亮色 f295→f317 平均亮度 248.4→189.9；暗色 f710→f735 4.7→80.2）均单调平滑，tile 差值与相邻帧残差无单帧异常 → 60fps 录屏里看不到闪帧，残留闪只可能是 120Hz ProMotion 单帧 / CAMetalLayer 合成 / SwiftUI 根 ZStack 拆树导致的真机独有现象。
- 修复 #2：① 退场瞬间（t=1.94）把舞台换成预解码的 `_full.png` 静态 UIImageView 快照（与 Metal 输出同图、同尺寸、同缩放 1.005），隐藏 MTKView 与 SwiftUI FX 后再做 0.42s CoreAnimation alpha 淡出——淡出期间不再有 CAMetalLayer 参与；② `AriaSRootView` 不再在 `onFinished` 里把开屏从 ZStack 移除（`showBrandIntro` 永不为 false），改为舞台自身在淡出完成后 `isHidden = true` 并拆掉 MTKView/FX，避免根 ZStack 重算 Liquid Glass / blur LibraryView 造成 1 帧闪。
- 版本 0.3.0 (31)：模拟器 Debug 编译通过并启动到库截图确认；设备 IPA `out/AriaS-0.3.0-unsigned.ipa` 212,909,974 B，SHA-256 `b61e832217e64316afc1629e730dd2d9a1db151a5387120fe9228ad01087d017`，包内 0.3.0/31、CFBundleIconName=AppIcon、ad-hoc 严格签名通过。真机是否还闪待 Yi 验收（建议若仍闪，用另一台手机 240fps 慢动作拍屏幕以抓 120Hz 单帧）。
### 15.32 [Neon 2026-12-16] AriaS 0.3.1 (32)：开屏真因根治（Safe-Area 12.5pt 错位双影 + 扫光爆白 + sRGB 统一）与「设置 → LilaS」四格应用图标切换器

- 真机录屏逐帧定位真因：复核两段实机录屏确认闪屏不在退场淡出段，而在定格前 `t ≈ 1.56–1.74s`（主花瓣 2–3 帧爆白回落 + 右下 3 朵小丁香花上下双影重影跳位）。根因有三：① `BrandIntroStageViewController` 的 `mtkView` 按全屏居中而 `fxHosting` 未关闭 Safe Area，被灵动岛挤低约 12.5pt，造成落瓣与 3 朵小花错位重影；② `sweep` 光带过窄过亮（`0.08` 宽、`+0.25` 叠加）以 `easeInOutCubic` 峰值速度在 2–3 帧掠过花瓣引发 OLED 白闪；③ `viewDidLayoutSubviews` 对已设缩放 `transform` 的视图改 `frame`，且 `MTKView`（`DeviceRGB`）与 `UIImageView`（Display-P3）色彩空间不一致。
- 修复（`LilaSBrandIntroView.swift`、`BrandIntroShaders.metal`）：① 新增共享正方形 `stageContainerView`，同框托管 `mtkView`、`fxHosting`（`safeAreaRegions = []` + `.ignoresSafeArea()`）与退场快照 `snapshotView`，统一由 `bounds`+`center`+单一 `transform` 驱动，彻底消除安全区错位与帧间缩放滞后；② 扫光改为 1.28–1.90s 柔和宽带微光（带宽 `0.08→0.22`、强度降为柔和呼吸光），`calibrate` 改为 `easeInOutCubic(1.54..1.78s)`；③ 纹理与 `CAMetalLayer` 显式统一 `CGColorSpace.sRGB`。iPhone 17 模拟器 9s 完整录屏逐帧确认 `0.0px` 对齐、零双影、零白闪。
- 应用图标切换器（`SettingsSubpages.swift`、`Assets.xcassets`、`project.yml`）：仅复用既有 3 张 1024×1024 图标原图，新增 `AppIconLight` / `AppIconDark` / `AppIconTinted` 三组单态备用图标集及 256px 紧凑预览图集，在 `project.yml` 开启 `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES` 与 `INCLUDE_ALL_APPICON_ASSETS`；在「设置 → LilaS」开屏动画卡片下方新增同风格 4 格「应用图标」卡片（跟随系统三态 / 浅色 / 深色 / 纯色玻璃，手动切换，不随 App 内外观自动弹系统窗）。
- 产物与验包：`out/AriaS-0.3.1-unsigned.ipa`（218,520,569 字节，SHA-256 `a43d82ff27d367ac6ca506a583f0558dc95026d143e73bf9a86d329a24ba8557`），`Info.plist` 实测 `0.3.1 (32)`、`CFBundleIcons` 与 `CFBundleIcons~ipad` 均完整含 `AppIcon` 主图标及 3 个 `CFBundleAlternateIcons`、9 个 arm64 引擎 framework 齐全、ad-hoc 严格签名通过。真机实测待 Yi 验收。
### 15.33 [Neon 2026-12-17] AriaS 0.3.2 (33)：中/日/英三语界面切换、文字编码白话化、详尽隐私免责、克制版第三方致谢与容器图标提示

- 新增应用内即时三语切换（`AppLocalization.swift`、`LilaSGalApp.swift`、`SettingsView.swift`、`SettingsSubpages.swift`、`AlbumHome.swift`、`LibraryView.swift`、`GameDetailSheet.swift`、`FloatingMenuButton.swift`）：在「设置 → 外观与色彩」中新增「语言 / Language」选项（`跟随系统 / 简体中文 / 日本語 / English`），免重启实时切换首页、收藏、作品详情、悬浮球及全部设置子页。
- 优化「文字编码」（`GameItem.swift`、`SettingsView.swift`）：保留标题「文字编码」，去除晦涩的 `GBK / CP936 / Shift-JIS / CP932` 技术括号，仅展示 `自动识别 / 简体中文 / 日文原版 / 繁体中文 / Unicode`，并补充小字说明「仅用于老引擎防乱码（如对话出现火星文时切换），不影响软件界面语言」。
- 重写「隐私与免责声明」与「第三方组件与致谢」（`SettingsSubpages.swift`）：隐私与免责声明扩充为完整 6 节（纯本地离线零收集、联网边界、本地文件与权限、版权归属与合法自备副本免责、兼容性与存档安全、声明更新与联系）；原「开源许可与授权」改版为克制体面的「第三方组件与致谢」，移除刺眼的 `MPL-2.0` / `商业授权许可` 标签并同步三语。
- 图标切换 `-54` 友好提示（`SettingsSubpages.swift`）：识别 LiveContainer 等容器侧载导致的 `OSStatus -54` 权限限制，展示明确友好的中文/日文/英文说明。
- 验收与产物：iPhone 17（iOS 26.5）模拟器英文/日文双语实机启动截图验收通过；设备 Release IPA `out/AriaS-0.3.2-unsigned.ipa`（218,568,487 字节，SHA-256 `26d46e76e32eb4b370a9b2936b6e624ae76aa098b04ca723c905517f858f4c66`），`0.3.2 (33)`、9 框架齐全、`CFBundleAlternateIcons` 完整、ad-hoc 严格签名通过。

### 15.34 [Neon 2026-12-18] AriaS 0.3.3 (34)：真机双引擎重编（krkr2 motionplayer `varibleKeys`；artemis `pc-hlsl` 着色器回退 + P0-1/2/3 与 P1-4 内存/回读修复）

- `scripts/build_krkr2_ios.sh`（《魔女的夜宴》）：motionplayer 那个拼错的只读别名 `varibleKeys` 原先只有实例级属性，`startup.tjs` 直接写 `Motion.Player.varibleKeys = []`（类对象）会抛 `Invalid operation for Read-only or Write-only property [member=varibleKeys]` 并中断加载。补丁在 `cpp/plugins/motionplayer/main.cpp` 为 `<Player>` / `<EmotePlayer>` / `<D3DEmotePlayer>` 三处统一改用 `NCB_PROPERTY_RAW_CALLBACK(varibleKeys, …)` 类对象安全回调：类对象写入改落静态缺省值、实例级语义不变（拼写 `varibleKeys` 保持上游原样，不改名）。
- `scripts/build_artemis_ios.sh`（《ATRI》，全部为 marker 守卫的幂等补丁）：① `pc-hlsl` 着色器回退（`src/runtime/events.rs`）——移动端 `[lyshader]` 声明的是 `system/shader/mb/*.glsl`，而 art3m1s-render 运行时 shader ABI 是 D3D9 形状的 Artemis HLSL，直接编译 GLSL 会报 `Artemis HLSL has no void ps() function`，改为优先解析同归档内同级 `pc/<name>.hlsl`；② P0-1 `pcm-budget-bytes`（`crates/shinki-emu-art3m1s-core/src/audio/mixer.rs`）——把「解码帧数」当「字节数」与常量比较，实录预算是声明值的 8 倍（约 268MB），撞 64 voice 表还会返回错误直接杀掉会话，改为字节精确预算 + 淘汰最旧 voice（不再报错）+ 换行时替换 voice bus 上的旧 voice + 超预算/解码失败降级静音；③ P0-2 `lyedit-prune`（`src/compositor/lyedit.rs`）——`LayerEditQueue::states` 每层常驻 3.6–8.3MB RGBA CPU 拷贝直到 `Compositor::reset`，改为层已销毁或已重指即剪枝；④ P0-3 `atlas-recycle`（`src/text/glyph.rs`）——运行时渲染器原为 `with_atlas_density(usize::MAX, 1)` 无上限，改为软限 12 页（每页约 9MB），按 LRU 回收无活消息层引用的页，仅当所有页都还被引用时才超限增长（字形不丢、不指向已回收页）；⑤ P1-4 `readback-staging`（`crates/art3m1s-render/src/backend/metal/mod.rs`）——`readback()` 原来每帧新分配数 MB staging buffer，改用一块只增不减的共享 staging buffer。
- 真机构建（VM `/Volumes/Build/AriaS-032`，全暖缓存）：先 `export PATH=/Users/asahi/tools/bin:$PATH`（GNU Bison 3.8.2 + 离线 `rustup` shim）、`SHINKI_EMU_WORK_ROOT=/Users/asahi/.cache/shinki-krkr2-work`、`LILAS_ENGINE_WORK_DIR=/Volumes/Build/engines/{artemis,krkr2}` + `CARGO_TARGET_DIR=<同上>/cargo-target`，再分别跑 `./scripts/build_artemis_ios.sh aarch64-apple-ios`（约 2 分钟，cargo 增量 `Finished release in 1m 18s`）与 `./scripts/build_krkr2_ios.sh aarch64-apple-ios`（约 2 分钟，vcpkg 二进制缓存全命中）。产物：`ios/Vendor/Frameworks/artemis.framework/artemis` 31,539,064 B，SHA-256 `581fcd5d04b0ec9cc1369dae6c2abd0c9f2577d335e6e2773cb00ea20e119e1b`（旧 0.3.2 为 `b6bc420e…`）；`ios/Vendor/Frameworks/krkr2.framework/krkr2` 46,771,000 B，SHA-256 `32bd576c3df32f073b20f54fe67be41a4d253ce2284b7c6677efc5724a062691`（旧 0.3.2 为 `896f8f17…`）。两者均 `Mach-O 64-bit dynamically linked shared library arm64`、构建日志零 error；krkr2 15 个内置 NCB 插件（motionplayer / emoteplayer / layerExDraw / KAGParserEx / ScriptsEx / TextRender / getSample / psbfile / fstat / PackinOne / layerExBTOA / layerExRaster / layerExAreaAverage / util_generic / lzfs / json / taglist）全部保留，`varibleKeys` UTF-16LE 字符串在二进制命中（偏移 0x1ffb118）。
- 版本与打包：`ios/project.yml` 的 `MARKETING_VERSION` `0.3.2`→`0.3.3`、`CURRENT_PROJECT_VERSION` `33`→`34` 并加 0.3.3 (34) 注释（`build_ipa_macos.sh` 的 IPA 文件名取自 `grep -m1 MARKETING_VERSION | sed`，改版本后须回读确认取值，首次打包即因漏改字面值产出 `AriaS-0.3.2-unsigned.ipa` 而重打一次）。打包直接跑 `./scripts/build_ipa_macos.sh device`，未改该脚本——它按 `ios/Vendor/Frameworks/*.framework` 原样嵌入，因此不重编其余 7 个未变框架；Rust core 命中暖缓存（`Finished release in 0.23s`）、`xcodegen generate` 重生成工程、`xcodebuild clean build` Release 一次通过。`out/AriaS-0.3.3-unsigned.ipa` 218,550,501 B，SHA-256 `745c65d8bfdb20bb70be7961c59eb14d0583f01d6a9570275c44bf7596e0c4d7`，Windows 侧副本回读哈希一致。
- 验包（解包到 `/Volumes/Build/SimAppTmp/ipa033_check`，验完已删）：`Info.plist` = AriaS / `com.lilasgal.app` / `0.3.3 (34)` / MinimumOSVersion 17.0 / `UIFileSharingEnabled` 与 `LSSupportsOpeningDocumentsInPlace` 均 true；主图标名 `AppIcon` 写在 `CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName` 与 `CFBundleIcons~ipad:CFBundlePrimaryIcon:CFBundleIconName`（actool 结构，顶层无独立 `CFBundleIconName` 键），`CFBundleAlternateIcons` 含 AppIconLight / AppIconDark / AppIconTinted。9 个框架（LilaCMVS / LilaONS / artemis / crysirror / ethornell_rs / krkr2 / rfvp / sena_rs / siglus_rs）全部 `arm64`，主程序 `LilaSGal` arm64 8,858,480 B，`codesign --verify --strict --deep` 通过（ad-hoc，`flags=0x2(adhoc)`）。包内 `artemis` / `krkr2` 与本次构建产物逐字节比对：仅 16 字节差异且全部落在前 8KiB 的 Mach-O 头/加载命令区（codesign 写入的 flags、`__LINKEDIT` 尺寸与新增 `LC_CODE_SIGNATURE`），偏移 8192 至签名起点完全一致 → 确认包内引擎就是本次重编产物；签名后文件分别增至 31,618,944 B / 46,880,640 B（+79,872 / +109,632 签名尾部）。侧载需重签，真机（《魔女的夜宴》启动不再报 varibleKeys、《ATRI》显存/内存与回读）待 Yi 验收。
### 15.35 [小染 2026-12-18] SPRB 《Summer Pockets REFLECTION BLUE》siglus_rs READBACK_TIMEOUT 根因与修复（模拟器复测通过）

- **根因**：`siglus_rs` 的 `shinki/shinki-emu-siglus_rs/src/frames.rs::Readback::poll()` 在 reserve slot 时设 `deadline = now + 5s`，函数开头先判 `now >= deadline` 并直接报 `SHINKI_EMU_SIGLUS_READBACK_TIMEOUT`（`native frame readback exceeded five seconds`），之后才调 `renderer.poll_frame_rgba(pixels)`。VM 模拟器上引擎 `host.step(0)` 加载标题资源时单步可达数十到上百秒（日志 820.287 第 60 帧 → 965.751 超时之间 ~145 秒无日志），step 返回时 5 秒窗口早已过期，`poll()` 没查完成态就直接失败——其实 GPU map 早已完成（前 60 帧 3 秒内正常出帧）。属于**引擎逻辑 bug（超时检查时机错）**，并非 GPU 5 秒内完不成。
- **修复（最小）**：把 deadline 检查移到 `poll_frame_rgba(pixels)` 返回 `None`（仍未完成）之后，先查完成再判超时——若 readback 已完成即使跨过 5 秒也正常返回。补丁 `patches/siglus/0011-frames-readback-deadline.patch`；`scripts/build_shinki_rust_engine_ios.sh` 新增 `DSH-PATCH-SIGLUS-READBACK` 幂等应用块（+17 行）。
- **VM 复测（AriaS 0.3.2 (33) / VM iPhone 17 iOS 26.5 / x86_64 模拟器 siglus_rs，原版 Gameexe.dat MD5 6c81…）**：`open() OK raster=1920x1080` → 45s 背景 CG → 70s 到达标题画面（Summer Pockets REFLECTION BLUE 标志 + START / CONTINUE / LOAD / CONFIG / QUIT）；`SimAuto` 点 START (0.20, 0.32) 进入开场正文（「永遠みたいな夏を、駆け回っていた」「どんなに遊んでもやることは尽きなくて」）；全程无 `READBACK_TIMEOUT`/FAILED，内存 396–407 MB。截图 `fix_70_rot.png`、`fix_70_menu_crop.png`、`fix_click_a/b/c_rot.png`、日志 `fix_70.log`/`fix_click.log`。
- **修改文件**：`scripts/build_shinki_rust_engine_ios.sh`、新增 `patches/siglus/0011-frames-readback-deadline.patch`、`docs/TEST-GAMES.md`（追加 22:40 VM 复测笔记）。回滚：`git checkout -- docs/TEST-GAMES.md scripts/build_shinki_rust_engine_ios.sh && rm patches/siglus/0011-frames-readback-deadline.patch`；VM 旧二进制备份 `/Volumes/Build/tmp/arias_vm_sprb/old_siglus_rs_x86_64.bin`。
- **附注**：VM 上 siglus_rs 源码为 `/Volumes/Build/siglus_rs_src/src`（pin 3cdd4a84，vendor/kira 用 tesselode/kira 2a2be6ed，cpal URL 改 RustAudio/cpal）；重编 `cargo build --target x86_64-apple-ios --release` 6m09s，dylib 26,115,720 B 装进模拟器 App（ad-hoc 签名 + 严格校验通过）。真机 arm64 尚未重编。

### 15.36 [Neon 2026-12-19] AriaS 0.3.4 (35)：统一 2A 品牌加载舞台、Siglus 汉化兼容与真机重编、SoftPAL/FVP 引擎修复、Carbon P0–P3 全栈加固与出包

- **统一游戏加载页 2A（`PlayerContainerView.swift` + `PlayerContainerView+SimTest.swift` + `ShinkiEngineSession.swift`）**：彻底移除旧版灰框菊花与暴露底层框架名的 `正在启动 xxx_rs 引擎…` 文案，替换为轻量级 `LilaSGameLoadingStage`（随外观切换纯黑/纯白沉浸满屏舞台 + 30fps `Canvas` 五瓣早春紫丁香呼吸微光与涟漪花蕊 + 斜体 `LilaS` 水印与作品名 + 左上角液态玻璃「返回」胶囊，三语本地化齐全，零 2K 大图常驻开销），并将 `#if targetEnvironment(simulator)` 自动化钩子独立拆出为 `PlayerContainerView+SimTest.swift`。
- **Siglus 汉化包与 Steam 多语言官中兼容 + 双端重编（`detector.rs` + `ShinkiEngineSession.swift` + `patches/siglus/0012-chinese-variants-and-steam-zh.patch`）**：① `detector.rs` 原生识别免改名的 `SceneZH.pck` / `Scene.chs` / `Scene.gbk` / `GameexeZH.dat` / `Gameexe.chs` / `Gameexe.gbk` / `SteamConfig.ini`；② `ShinkiEngineSession` 在检测到汉化或官中文件且编码为简繁/自动时向 `siglus_rs` 注入 `resource_language = "chs"`；③ `siglus_rs` 同时合入 `0010`（wgpu limits）、`0011`（SPRB readback 先查完成再判 5s 超时）与 `0012`（扩展 `chs_pair_paths`、`SCENE_PCK_CANDIDATES`、内存中自动恢复汉化包 EXE 密钥且不破坏上游单测，并在 `Chs` 或 `SteamConfig.ini` `schinese` 时将 `ctx.globals.system.language_code` 设为 `"zh"` 以激活 `CLANNAD` 等 `dat/*.dbs` 简体中文列）。
- **SoftPAL / FVP / ONS / CMVS 引擎与垫片修复加固**：① 新增 `patches/softpal/0001-wgpu-limits-adapter.patch`（`sena_rs` 钳制 `required_limits: adapter.limits()`）；② 新增 `patches/fvp/0001-readback-and-panic-diagnostics.patch`（修复 `rfvp` 存档截图与转场遮罩 5s 同步回读 `.expect()` 引发的 `RFVP_NATIVE_WORKER_PANICKED`，改为非致命 `try_map_to_rgba8` 降级 + 30s 上限 + 纹理缺失白图兜底 + panic 明文透出）；③ `shinki_ons_shim.cpp` 改为 3 槽 `shared_ptr` 帧租约池、移除劫持全局 `stderr` 的 `freopen`、暴露 `encoding` 配置项（不再硬编码 `GBK`），并清理死文件 `lilaons_engine_entry.cpp`；④ `engines/cmvs/{shim.mm,cache.rs,overlay.rs}` 补齐空指针守卫、3 槽帧缓冲复用、APFS 大小写不敏感解析与缓存快速命中短路。
- **Carbon P0–P3 全栈加固与精简**：① `ShinkiEngineSession` 补齐 `retainedBoxEpoch` 防重入 UAF、排队等待 `stop()` 全部关闭回调、补发 `open()` 期间窗口尺寸变更、过滤 `naga/wgpu` 着色器刷屏日志；② `MetalFrameCanvasView` 升级为 3 槽 `MTLTexture` 环形缓冲 + `DispatchSemaphore(3)` 消除 CPU/GPU 同纹理并发撕裂；③ `LocalGameSchemeHandler` 将开放区间 `Range: bytes=0-` 钳制为 2 MB 分片防大视频 OOM，并清理早期取消的 `cancelledTasks`；`TouchOverlayUIView` 修复 `<38ms` 短按期间取消导致左键卡死按下；`GamepadInputBridge` 补齐失焦/菜单打开时的按键释放；④ `ZipExtractor` 消除 `UInt64` 加法溢出与 `"."` 根目录覆盖隐患；`tools.rs` 改为预扫描配额 + 临时目录原子提交；⑤ `LilaSBrandIntroView` 在保持非跳过与真机零闪退场（`view.isHidden = true`）完全不变的前提下，于 `finishOnce()` 释放 `finalSnapshotImage` 与 `BrandIntroAssetCache`（冷启后立省 ~100–240 MB 内存）；`DesignSystem` 三套玻璃修饰器收敛为泛型 `lilasGlass(in:)`，`CoverArtworkCache` 改为 ImageIO 后台 900px 降采样缩略图 + 32 项上限与内存警告清理。
- **编译、验包与未实测声明**：① Rust `cargo test -p lilas-core` 46/46 全过，`siglus_rs` / `sena_rs` / `rfvp` 上游 `core-ci.py` 宿主单测全过；② 重编 `LilaSCore.xcframework` 及 5 个引擎框架（`LilaONS` / `LilaCMVS` / `siglus_rs` / `sena_rs` / `rfvp`）的 `x86_64` 模拟器与 `arm64` 真机双端产物，其余 4 个未变 `arm64` 框架（`artemis` / `crysirror` / `ethornell_rs` / `krkr2`）原样沿用 `0.3.3`；③ 产出 `out/AriaS-0.3.4-unsigned.ipa`（**218,602,559 字节**，SHA-256 `b7eaf4f031efe75796ba4f32e6a52729e19d5372179b1c608bc4e19bcab837e1`），解包核验 `Info.plist` 为 `0.3.4 (35)`、主程序与全部 9 个嵌入 `.framework` 均为 `arm64` 且导出 `_shinki_emu_query`、`codesign --verify --strict --deep` 通过；④ **按 Yi 指令，本版出包前跳过模拟器与真机游戏实测回归**，实际游玩表现留待后续真机/模拟器验收。VM `0.3.3` 旧版双端框架备份保留于 `/Volumes/Build/AriaS-034/backup_033/`。

### 15.37 [Neon 2026-12-19] AriaS 0.3.4 (36)：封面双源热度重排与候选预览 Sheet、03/01 手绘加载舞台、`#if !APP_STORE` 爱发电支持页与 9 框架 `AriaS*` 无损重包装瘦身

- **封面搜索升级（`CoverMetadataService.swift` + `GameLibraryStore.swift` + `GameDetailSheet.swift`）**：① 根治短英文如 `atri` 命中 4 票冷门作品 `a(t)rium` 的缺陷——改为并发请求 VNDB + Bangumi，完整解码 `votecount` / 多语别名与 Bangumi `rating.total`，按词边界精准匹配 + 社区投票热度对数加权 + 中/非中文亲和度综合打分重排（实测 `atri` / `Ar_官中_ATRI` / `素晴日` / `魔女的夜宴` 4/4 精准第 1）；② 后台导入保持零弹窗自动匹配，详情页手动点击「在线搜索并选择封面」改为弹出轻量 `CoverSearchPickerSheet`（顶部可临时改关键词而不篡改游戏显示名 + 双列 12 张 VNDB/Bangumi 缩略图点选下载）。
- **引擎加载视觉升级（`PlayerContainerView.swift` + `Assets.xcassets/GameLoading{Light,Dark}.imageset`）**：移除纯代码几何贝塞尔花瓣 `LilaSBreathingBlossomCanvas`，换装精修 600×600 真透明手绘资产——浅境采用 `03` 极简五瓣丁香星环（柔和呼吸微光 + 轻缓摇曳），深境采用 `01` 暗夜银线水彩紫丁香开放花环（慢速优雅顺时针旋转 + 淡紫呼吸光晕）。
- **`#if !APP_STORE` 爱发电支持与赞助页（`SettingsView.swift` + `SettingsSubpages.swift` + `AppLocalization.swift`）**：在「设置 → 关于」新增独立 `SupportSponsorView` 与统一常量 `AfdianSponsorConfig.pageURLString`（暂占位 `https://afdian.com/a/arias`），不锁任何核心功能，支持 Safari 打开与一键复制，连同日/英翻译词条均用 `#if !APP_STORE` 严格隔离；经 `SWIFT_ACTIVE_COMPILATION_CONDITIONS=APP_STORE` Release 干编实证零报错且二进制中 `afdian` 字符串与 `SupportSponsorView` 符号均彻底归零（`0 / 0`）。
- **9 框架 `AriaS*` 无损重包装与全 `strip` 瘦身（`scripts/repackage_arias_frameworks.sh` + `scripts/build_ipa_macos.sh` + `EngineRegistry.swift` + `ios/project.yml`）**：① `EngineRegistry` 主名统一为 9 个 `AriaS*`（`AriaSKrKr` / `AriaSArtemis` / `AriaSSiglus` / `AriaSEthornell` / `AriaSFVP` / `AriaSSoftPAL` / `AriaSCMVS` / `AriaSONS` / `AriaSUnified`）并保留旧名回退兼容本地模拟器框架；② 新增 10 秒无损重包装脚本（不改源框架，改名 + `Info.plist` + `install_name_tool -id @rpath/AriaS*` + `strip -S -x` + `nm -gU` 强制校验 `_shinki_emu_query` + ad-hoc 重签），9 框架未压缩由 `381.94 MB → 357.59 MB`（净省 `24.35 MB`）；③ `project.yml` Release 启用 `STRIP_INSTALLED_PRODUCT=YES`、`DEPLOYMENT_POSTPROCESSING=YES`、`STRIP_STYLE=all`、`DEAD_CODE_STRIPPING=YES`、`SWIFT_REFLECTION_METADATA_LEVEL=none`，主二进制由 `8.45 MB → 2.8 MB`（-67%）。
- **交付与验包**：产出 `out/AriaS-0.3.4-unsigned.ipa`（**213,454,016 字节**，较 Build 35 净瘦身 `5.15 MB`，SHA-256 `0620d914271566c3f7b15558d701667baed2cae3eb26545e134099a18f010e66`），解包核验 `0.3.4 (36)`、`AppIcon` 三态备用图标齐全、9/9 均为 `AriaS*.framework`（`arm64` / `@rpath` / `_shinki_emu_query` 全过）、`codesign --verify --strict --deep` 通过。

### 15.38 [Neon 2026-12-19] AriaS 0.3.5 (37)：移除 `SWIFT_REFLECTION_METADATA_LEVEL=none` 根治 SwiftUI 冻结、完成 Release 模拟器双境实启视觉验收与真机发包

- **问题复盘与修复（`ios/project.yml`）**：`0.3.4 (36)` 误在 Release 开启 `SWIFT_REFLECTION_METADATA_LEVEL: none`，移除了 SwiftUI `AttributeGraph` 绑定 `@State`/`@AppStorage`/`@Environment` 所需的 `__swift5_fieldmd` 反射段，导致真机进首页出现浅底白字、封面全丢与点击无响应。本版彻底删除该行（保留安全的符号表裁剪 `STRIP_INSTALLED_PRODUCT=YES`、`STRIP_STYLE=all`、`DEAD_CODE_STRIPPING=YES` 与 9 框架 `AriaS*` 无损 `strip -S -x`），并将版本升至 **`0.3.5 (37)`**。
- **模拟器 Release 实启验收（iPhone 17 iOS 26.5，与真机完全一致的 Release 裁剪 + `AriaS*` 重包装）**：① 验证主二进制完整保留 `__swift5_fieldmd`（`0x3318` B）；② 真实冷启并目视核验深色与浅色首页（配色、8 张封面、收藏数字、`@Environment(\.colorScheme)` 实时切换全部恢复正常）；③ 实拍横屏浅境 `03` 极简五瓣丁香星环与深境 `01` 暗夜水彩紫丁香开放花环加载舞台（真透明融合、柔光晕零方框），并实证重包装后的 `AriaSArtemis.framework` 正常加载并初始化《ATRI》。
- **真机产物与同步**：产出 `out/AriaS-0.3.5-unsigned.ipa`（**213,478,017 字节**，SHA-256 `7cff1717154ca8bee56504edbe54ac27a1a11736ec6ffdfec1540d06a63b3116`），解包复核 `0.3.5 (37)`、主程序 `2.9 MB`（`__swift5_fieldmd` `0x32e8` B 在位）、9/9 `AriaS*.framework`（`arm64`/`@rpath`/`_shinki_emu_query`）及 `codesign --verify --strict --deep` 全项通过；同步推送纯净版至公开仓 `AriaS`。
### 15.39 [Neon 2026-12-19] AriaS 0.3.5 (38)：修齐 `AriaS*` 重命名遗漏、全 8 模拟器引擎 Release 实机级目视验收通过并同步双仓发包

- **根因定位与精准修复**：
  1. `ios/LilaSGal/Engine/KrKr2IOSCompatibilityShim.swift:27`：将 `guard frameworkName == "krkr2"` 改为兼容 `"AriaSKrKr" || "krkr2"`，根治 `0.3.5 (37)` 重包装后 iOS 26 后台线程触发 `BSServiceMainRunLoopQueue` 主线程断言（`SIGTRAP`）导致 KRKR2 游戏（《天使纷扰》《魔女的夜宴》）进游戏秒闪退。
  2. `ios/LilaSGal/Engine/ShinkiEngineSession.swift:759-777` & `engines/cmvs/shim.mm:254`：① 将 `game_uuid` 判定由 `"LilaCMVS"` 改为兼容 `"AriaSCMVS" || "LilaCMVS"`，根治 CMVS（《天津罪》）报「缺少 CMVS 游戏标识或目录」；② 审计全 9 框架二进制字符串发现仅 CMVS 硬编码了 `LilaCMVS.framework/Noto.otf`，在宿主未指定自定义字体且框架同目录存在 `Noto.otf` 时自动透传为默认字体（免重编框架），并同步更新 `engines/cmvs/shim.mm` 及公开仓 `AriaSEngineSession.swift`。
  3. `ios/LilaSGal/Player/PlayerContainerView.swift:833-903`（同步公开仓）：将 `LilaSGameLoadingStage` 外层由 `ZStack(alignment: .topLeading)` 改为居中 `ZStack` + 独立 `.overlay(alignment: .topLeading)` 返回胶囊，消除竖屏转横屏瞬帧加载图偏边现象。
  4. `ios/project.yml`（双仓）：Build 号升至 **`0.3.5 (38)`**。
- **模拟器 Release 全 8 `AriaS*` 引擎实测与人工目视验收（iPhone 17 iOS 26.5，开启 `lilas.debug.enabled` 日志落盘，8/8 均为真实游戏渲染帧、0 闪退、0 报错弹窗）**：
  - `AriaSKrKr`（《魔女的夜宴》中文原生弹窗 + 《痴情哥哥与病弱妹妹》蓝光开场 CG，`[Shim]` 护盾生效）
  - `AriaSCMVS`（《天津罪》1280×720 标题主菜单，`configCount=3`，`Noto.otf` 中文字体正常）
  - `AriaSONS`（《素晴日》640×480 开场日文声明页）
  - `AriaSArtemis`（《ATRI》Front Wing 品牌开场）
  - `AriaSSiglus`（《CLANNAD》1280×960 Key 品牌开场）
  - `AriaSEthornell`（BGI《素晴日 HD》800×600 ケロQ 品牌开场）
  - `AriaSFVP`（《色世界》1024×640 蓝天羽毛开场 CG）
  - `AriaSSoftPAL`（《恋×シンアイ彼女》1280×720 CAUTION 画面，wgpu Metal 渲染正常）
- **真机 IPA 交付与公开仓双配置验证**：
  - 产出 `out/AriaS-0.3.5-unsigned.ipa`（**213,478,107 字节**，SHA-256 `5f4c960df361839d7ace22ff90ed40284d981d1b09c8f22b88ba1c20edd0838e`），解包复核 `0.3.5 (38)`、主二进制 `2.9 MB`（`__swift5_fieldmd` `0x32e8` B 在位）、9/9 `AriaS*.framework`（含第 9 个设备专有 `AriaSUnified`：`arm64`/`@rpath`/`_shinki_emu_query` + `AriaSCMVS.framework/Noto.otf`）及 `codesign --verify --strict --deep` 全项通过。
  - 公开仓 `AriaS` 通过纯净度/UTF-8 审计（0 泄漏、0 坏字节）及 VM 常规 Release（`0.3.5 (38)`）+ `APP_STORE` Release（`AFDIAN_STRINGS=0`、`SPONSOR_SYM=0`）双配置编译验证。