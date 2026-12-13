# LilaSGal 项目说明书（给接手的 AI / 工程师）

> [Muse 2026-12-13] 项目已改名 **AriaS by LilaS**（AriaS 为主名，LilaS 为品牌）；本文历史正文中的 LilaSGal 均指本项目，内部代码名与 Bundle ID 保留不变。

> 版本：2026-12-09 · 维护者：DSH（苏苏）· 面向读者：第一次接触本项目的 AI 助手或工程师
> 读法建议：先看第 1、2 节了解边界与现状；要动手改代码先看第 5、6、7、14 节；要接着修 bug 看第 10 节。

---

## 1. 这是什么

**LilaSGal 是一个 iOS 上的 galgame（视觉小说）启动器**：把多种日式 AVG 引擎以**动态 framework** 的形式嵌进 App，用统一的 C ABI（Shinki ABI v3）`dlopen` 加载、跑游戏、把画面交给宿主渲染。

- 目标：一台 iPhone 上装一个 App，丢进不同引擎的游戏目录就能玩。
- 非目标：不做游戏分发、不做转区翻译、不做云存档、不做 Android（当前只 iOS）。
- 授权边界：只做**引擎兼容层**，引擎代码来自上游开源移植（krkr2 为 BSD/MIT 系、Rust 引擎为 MPL-2.0）；manifest 里 `policy.zero_gpl = true`，引入了许可证白名单。

---

## 2. 现状速览（2026-12-09）

| 能力 | 状态 |
|---|---|
| App 能装、能启动、能识别游戏 | ✅ |
| krkr2 引擎：**首次**进入游戏 | ✅ 真游戏实跑（星光咖啡馆与死神之蝶，1920×1080） |
| krkr2 引擎：**返回库 → 再进** | ❌ 报 `KRKR_NATIVE_EXCEPTION`（只读属性），**根因已定位 90%**，见第 10 节 |
| 会话保活（绕开二次进入） | ✅ 已上线：返回库不销毁引擎，再进直接 resume |
| siglus_rs 引擎 | ✅ 合成工程 `open() OK 1280x720`；Siglus / RealLive / AVG32 / UK2 同属此 framework，仅 Siglus 验证过 |
| ethornell_rs / rfvp / sena_rs | ⚠️ 打包 + `dlopen` + ABI 校验通过，**没有真游戏验证** |
| 引擎识别（detector） | ✅ 可给 **22 个引擎 id** 打分（覆盖面接近 Aether 的 24 个），但「识别」≠「能跑」 |
| 交付物 | IPA 0.2.0 (11)，88,065,574 B，sha256 `8aab57d0…35c2` |

---

## 3. 架构分层

```
┌─────────────────────────────────────────────────────────┐
│ LilaSGal iOS App（Swift 18 文件 / ~7.5k 行）             │
│  LibraryView → PlayerContainerView → ShinkiEngineSession │
│  · 游戏库/扫描 · 播放器容器 · 会话保活 · 诊断日志         │
└───────────────┬─────────────────────────────────────────┘
                │ dlopen + dlsym("shinki_emu_query")
┌───────────────▼─────────────────────────────────────────┐
│ Shinki ABI v3（C 结构体：query / open / control / ...）  │
└───────────────┬─────────────────────────────────────────┘
                │ .framework（每个引擎一个 dylib）
┌───────────────▼─────────────────────────────────────────┐
│ 引擎层                                                   │
│  krkr2.framework        ← C++（KiriKiri2/KAG）           │
│  siglus_rs.framework    ← Rust（Siglus/RealLive/AVG32/UK2）│
│  ethornell_rs.framework ← Rust（BGI/Ethornell）          │
│  rfvp.framework         ← Rust（FVP/Favorite）           │
│  sena_rs.framework      ← Rust（SoftPAL）                │
└─────────────────────────────────────────────────────────┘
                ▲
                │ 规则打分为主
┌───────────────┴─────────────────────────────────────────┐
│ rust/lilas-core（Rust 6 文件 / 936 行）                  │
│  detector.rs：扫目录、认引擎、算置信度、挑入口文件        │
└─────────────────────────────────────────────────────────┘
```

**关键设计**：引擎一律编成 `.framework` 嵌进 `LilaSGal.app/Frameworks/`，App 用 `dlopen` 在运行时按需加载；五个引擎的 ABI 入口统一为 `shinki_emu_query`。这样引擎之间、引擎与 App 之间不静态链接。

---

## 4. 目录与文件地图

```
E:\Antigravity\LilaSGal\
├── ios/                     iOS App（Swift）
│   ├── LilaSGal/App/            LilaSGalApp.swift（入口 + 模拟器钩子）
│   ├── LilaSGal/Engine/         ShinkiEngineSession.swift（ABI 调用、stop/evict）
│   │                            EngineRegistry.swift（framework 发现）
│   │                            GameSessionKeeper.swift（会话保活）
│   ├── LilaSGal/Player/         PlayerContainerView.swift（渲染容器、start/keep/adopt）
│   ├── LilaSGal/UI/             LibraryView / SettingsView 等
│   ├── LilaSGal/Bridge/         C 桥接头（Shinki ABI 结构体）
│   └── Vendor/SimFrameworks/    模拟器用 framework（x86_64）
├── rust/                    Rust 工作区
│   └── lilas-core/          detector.rs（规则识别）+ ffi.rs + tools.rs + tests/detect_probe.rs
├── engines/manifest.json    5 个引擎的 pin（repo / commit / asset / license / abi）
├── scripts/                 构建脚本（重点看 build_krkr2_ios.sh、build_shinki_rust_engine_ios.sh、build_ipa_macos.sh）
├── tools/                   xp3dump4.py（XP3 解包）、emit_siglus_probe.rs（造 Siglus 最小工程）
├── docs/                    见下
├── out/                     交付物（IPA 等；引擎 tarball 在 VM 上）
└── research/                只读研究资料（git 忽略）
```

### docs 里的四份关键文档

| 文件 | 用途 |
|---|---|
| `docs/ARCHITECTURE.md` | 原架构说明（较早，仍然有效） |
| `docs/ENGINE-BRINGUP.md` | 引擎构建/接线手册：矩阵、VM 前置依赖、补丁清单、自检命令、已知坑 |
| `docs/ENGINE-ACCEPTANCE.md` | **8 项验收矩阵**（把「能跑」和「完全适配」分开量化） |
| `docs/RUST-REPORT.md` | 语言选型评估（Swift/Rust/C++ 各自该待在哪层，为什么） |
| `docs/DSH-CHANGELOG.md` | 逐条变更记录 D1~D53，含每次失败的尝试与回滚原因（**排查历史都在这里**） |
| `docs/DSH-HANDOVER.md` | 夜间工作交接（补丁号、钩子、VM 环境、下一步） |

---

## 5. 核心概念

| 概念 | 说明 |
|---|---|
| **Shinki ABI v3** | 引擎 dylib 导出的 C 接口：`shinki_emu_query(&info)` 拿能力描述，`open(...)` 起会话，`control(...)` 传控制（暂停/输入/…），宿主轮询帧。具体结构体见 `ios/LilaSGal/Bridge/`。 |
| **render mode** | `cpu_rgba8`（引擎把帧放进内存，宿主上传纹理）与 `native_view`（引擎自己画到 CAMetalLayer）。krkr2/siglus 实测走 CPU 帧；detector 会给每个引擎标一个默认模式。 |
| **会话保活（GameSessionKeeper）** | 返回游戏库时**不销毁**引擎会话，只 `setPaused(true)` 并把会话与 security-scope 交接给 keeper；再进同一游戏用 `init(adoptedSession:)` 注入同一个会话直接 resume。这是**绕开 krkr2 二次进入 bug 的兜底**，代价是退出后仍占内存。 |
| **detector 规则** | `rust/lilas-core/src/detector.rs`：按「文件名 + 魔数 + 组合规则」打分，取最高分。例：`XP3` 魔数 → krkr 85；`startup.tjs` → krkr 45；`Gameexe.ini + Scene/*.x` → siglus 60；`Seen.txt` → reallive 65。当前能打 22 个引擎 id。 |
| **引擎 tarball** | CI/本地构建产物 `<fw>-ios-arm64.tar.gz`（设备）与 `<fw>-ios-sim-x86_64.tar.gz`（模拟器），解包后放进 `ios/Vendor/SimFrameworks/` 或设备构建用。 |

---

## 6. 构建环境（macOS 虚拟机内）

本项目**只在 macOS 上构建**（iOS 必需）。当前开发环境是一台 qemu 虚拟机：

- 连接：`ssh -i ~/.ssh/reims_vm -p 33133 asahi@127.0.0.1`（宿主机 Windows 侧用 `C:\Users\伊\.ssh\reims_vm`）
- 系统：macOS 26.x，Xcode 26.x，模拟器 iPhone 17 / iOS 26.5（UDID `A484D443-CDB4-4947-974C-745C46922C13`）
- 需预先装好的工具链（缺一就编不过，**都在 VM 内**）：

| 依赖 | 路径 / 安装方式 | 谁需要 |
|---|---|---|
| cmake / ninja / pkg-config / ccache | `~/tools/bin` | 全部 |
| Temurin JDK 17 | `~/tools/jdk/Contents/Home` | ethornell（ruffle 的 build.rs 要 javac） |
| CPython 3.12 | `~/tools/py312` | vcpkg 的 meson 要求 ≥3.10 |
| rustup（含 iOS target） | `~/.cargo/bin` | Rust 引擎 |
| Metal Toolchain | `xcodebuild -downloadComponent MetalToolchain` | App 编译（缺失会报 `cannot execute tool 'metal'`） |

- 网络：VM 内需要代理访问 GitHub。宿主机跑 Clash（`127.0.0.1:7897`），VM 侧通过反向隧道：宿主机执行
  `ssh -i <key> -p 33133 -R 17897:127.0.0.1:7897 -N asahi@127.0.0.1`，VM 内用 `http_proxy=http://127.0.0.1:17897`。
  **Clash 会自己退出**，构建前先确认 `curl -x http://127.0.0.1:17897 https://github.com/` 返回 200。

### 磁盘纪律（血泪）

- 每个引擎的 `cargo-target` 2~3 GB；VM 只有 80 GiB。**每次编完立刻 `rm -rf build/engines/<id>/cargo-target`**。
- 磁盘写满时，报错会伪装成「git index.lock 损坏 / vcpkg crash / rustc rmeta 失败」，很误导。
- 可以用 `rm -rf ~/LilaSGal/build/engines` 一次性回收 6 GB（产物都在 `out/engines` 与 `Vendor/`）。

---

## 7. 构建与打包命令

```bash
# 0) 进 VM
ssh -i <key> -p 33133 asahi@127.0.0.1
cd ~/LilaSGal
export PATH=$HOME/tools/bin:$HOME/.cargo/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
export http_proxy=http://127.0.0.1:17897 https_proxy=$http_proxy ALL_PROXY=$http_proxy

# 1) krkr2 引擎（模拟器 / 设备）
LILAS_ENGINE_WORK_DIR=$HOME/.cache/shinki-krkr2-work \
VCPKG_BINARY_SOURCES=files,$HOME/.cache/shinki-krkr2-work/vcpkg-binary-cache,readwrite \
  bash scripts/build_krkr2_ios.sh x86_64-apple-ios      # 模拟器
# 设备：把 x86_64-apple-ios 换成 aarch64-apple-ios

# 2) Rust 引擎（任选 siglus / ethornell / fvp / softpal）
LILAS_ENGINE_TARGET=x86_64-apple-ios bash scripts/build_shinki_rust_engine_ios.sh siglus

# 3) App
bash scripts/build_ipa_macos.sh simulator   # → ios/build/simulator/.../LilaSGal.app
bash scripts/build_ipa_macos.sh device      # → out/LilaSGal-unsigned.ipa

# 4) 装进模拟器
xcrun simctl install booted <LilaSGal.app 路径>
```

> `scripts/build_krkr2_ios.sh` 有 170 KB，因为**所有 krkr2 补丁都写在里面**（用 python heredoc 改上游源码，每段都有 `grep` 门控 + `Verified` 输出）。改这个脚本要非常小心引号与锚点。

---

## 8. 测试与诊断

### 8.1 模拟器环境变量钩子（真机也可用，Xcode scheme 里设同名变量）

| 变量 | 作用 |
|---|---|
| `LILAS_SIM_ENGINE_SELFTEST=1` | 逐个 `dlopen` 所有 framework + `dlsym("shinki_emu_query")`，验证「打包/签名/嵌入/ABI」四层 |
| `LILAS_SIM_AUTO_GAME=<标题>` | 启动后自动打开该游戏 |
| `LILAS_SIM_AUTO_MODAL=1` | 自动确认「提示类」弹窗 |
| `LILAS_SIM_RESCAN=1` | 强制重扫游戏库（新拷进去的游戏不用手点刷新） |
| `LILAS_SIM_REOPEN_LOOP=<n>` | 自动「进 → 退 → 再进」循环 n 次，复现二次进入问题 |
| `LILAS_SIM_KEEPALIVE_TEST=1` | 跑一次 keep → adopt 会话交接 |
| `LILAS_PROBE_GLOBAL=1` | 引擎侧探针：每帧把 VM/global 指纹写文件 |
| `LILAS_DUMP_ONCE=1` | 引擎侧一次性 dump 指定 storage |
| `LILAS_SKIP_UNINIT` / `LILAS_NO_EVICT` / `LILAS_UNINIT_VM_ONLY` | krkr2 teardown 诊断三开关 |

### 8.2 三个诊断文件（都在 App 容器的 `Documents/` 下）

| 文件 | 内容 | 谁写 |
|---|---|---|
| `Logs/last_launch.log` | 启动诊断（AppVersion、引擎、open() 结果、TJS 异常堆栈、寄存器 dump） | App + 引擎 spdlog |
| `dumped/setfail.txt` | **属性写入失败现场**：`hr / name / obj / objthis / flags` + 成员指纹 | `[DSH-PATCH-46]` |
| `dumped/dbgwin.txt` | 每个新 global 的指纹 + 四路 PropSet + DeleteMember 结果 | `[DSH-PATCH-47]` |

取文件：

```bash
C=$(xcrun simctl get_app_container booted com.lilasgal.app data)
cat "$C/Documents/dumped/setfail.txt"
grep -nE 'open\(\) (OK|FAILED)|APP_EXCEPTION' "$C/Documents/Logs/last_launch.log"
```

### 8.3 重要教训

**`spdlog` 在 `tTVPApplication::Run()` 与 `tjsInterCodeExec.cpp` 里的输出不会进 App 的 `last_launch.log`**（只有 `NativeSession.cpp` 与引擎既有日志能进）。所以在这些位置做诊断，**必须用 `FILE* + fprintf` 写文件**，不要用 spdlog。这条坑曾导致把「日志丢失」误判成「函数没被调用」，浪费了两轮。

---

## 9. 引擎矩阵与验收标准

`docs/ENGINE-ACCEPTANCE.md` 定义了 8 项：A1 启动 / A2 二次进入 / A3 存档读档 / A4 菜单右键 / A5 视频 / A6 字体 / A7 分辨率 / A8 崩溃恢复。

| 引擎 | 覆盖格式 | 打包+ABI | 当前得分 |
|---|---|---|---|
| krkr2 | KiriKiri2 / KAG | ✅ | **1.5 / 8**（A1 ✅，A2 ⚠️ 保活兜底，A6 ⚠️） |
| siglus_rs | Siglus / RealLive / AVG32 / UK2 | ✅ | **2 / 8**（A1 ✅ A6 ✅） |
| ethornell_rs | BGI / Ethornell | ✅ | 0 / 8 |
| rfvp | FVP / Favorite | ✅ | 0 / 8 |
| sena_rs | SoftPAL | ✅ | 0 / 8 |

**纪律**：打包、`dlopen`、ABI 导出**不算**这 8 项；没有实测截图/日志，只能写「已集成，未验证」。

---

## 10. 已知问题：krkr2 二次进入（当前主线）

### 10.1 现象

- 首次进入正常，`open() OK raster=1920x1080`。
- 返回库再进（或进程内第二次 start）→ `open() FAILED status=7` → App 弹 `KRKR_NATIVE_EXCEPTION`。
- 日志堆栈：

```
Invalid operation for Read-only or Write-only property [member=debugWindowEnabled]
@line(1) initialize.tjs
initialize.tjs(1)[(top level script) global]
```

### 10.2 已掌握的硬证据

| 观察 | 数据 |
|---|---|
| 会话 1 的脚本 global | `global=0x6000033700a0`，`debugWindowEnabled` 存在（type=string），四路 `PropSet` 全 0、`DeleteMember` 也 0 → **完全可写** |
| 会话 2 失败对象 | `obj=0x600003426620 objthis=0x600003426620`（**objthis == obj**），成员含 `System, Scripts, Storages, Plugins, Window, Layer, Debug, debugWindowEnabled, inXP3archivePacked, convertMode` |
| 关键判断 | 失败对象**不是**脚本 global（指针不同）；会话 2 里 global 指针**没变**（`dbgwin.txt` 只触发一次）→ **VM 与 global 跨会话复用** |
| 错误码 | `hr=-1007` = `TJS_E_ACCESSDENYED`，`flags=512` = `TJS_MEMBERENSURE`（`spde` 用的标志） |
| TJS 寄存器现场 | `%1`（要写入的值）是 **closure 对象**（object 0x141551750:0x…6620）；`%2`（目标）= 同一对象且 objthis=nil |

### 10.3 已证实「不是」的假设（别再走）

| 假设 | 实验 | 结论 |
|---|---|---|
| framework 卸不掉导致状态残留 | `dlclose` + `LILAS_NO_EVICT` 对比 | 不是；含 ObjC 类的 dylib 本来就不真卸载，但保持加载也一样失败 |
| 跳过 uninit 就能过 | `LILAS_SKIP_UNINIT=1` / `LILAS_UNINIT_VM_ONLY=1` | 不是 |
| 脚本 global 是只读的 | 四路 `PropSet` + `PropGet` | **global 可写**，排除 |
| `System` 对象是只读的 | 在 `global.System` 上做四路 `PropSet` | **也可写**，排除 |
| 失败时 DeleteMember + 重试写入即可 | `[DSH-PATCH-48]`（已回滚） | `del=0 retry_hr=0`，属性层成功，但脚本**自我重入 305 次**、`open()` 永不返回 → 重试不是修法 |

### 10.4 当前结论与下一步

> [Muse 2026-12-11] 已推翻 / 已过时：本节结论已被 QK-REVIEW.md §3、PLAN-KRKR2-SESSION2.md §1、DSH-CHANGELOG.md D57/D60/D72 推翻。真错是 startup.tjs 里读 ShortCutInitialPadKeyMap 等缺失插件全局（见 LilaSGalmemory.md §10 与 docs/evidence/2026-12-11-reentry/），`debugWindowEnabled` 只是兜底脚本写只读属性时的次生现象；不要按本节的 DeleteMember 方案重走老路。原文保留在下方，仅供追溯。

**结论**：会话 2 写的是一个 **KAG 每会话的上下文对象**，它在会话 1 创建后没有随会话销毁，身上带着旧的 `debugWindowEnabled`（closure 形态），于是 `spde` 走 setter 路径 → ACCESSDENIED。

**下一步（明确，一次只动一个变量）**：
在 **会话开始时**（`TVPBeginSystemSession()`，`[DSH-PATCH-31]` 已在此做会话级重置）定位该上下文对象并 `DeleteMember("debugWindowEnabled")`，让会话 2 的脚本看到与会话 1 相同的初始状态。**不要在失败点重试**（会触发脚本自递归）。

若该做法不行，退路：hook `Scripts.exec` 的存储名，在 `initialize.tjs` 首次执行前清理；或研究 `@set(PACKED=1)` 预处理状态为何跨会话不同（脚本靠它防重入）。

### 10.5 兜底方案（已上线）

`GameSessionKeeper` 保活：返回库不销毁会话，再进直接 resume。**用户侧表现正常，但二次进入绕过了重新初始化**，不是根治。

---

## 11. 补丁清单

### 11.1 krkr2（写在 `scripts/build_krkr2_ios.sh` 里）

| 编号 | 作用 | 状态 |
|---|---|---|
| `#24` | iOS 图形缓存 192 MB + 源码级断言 | 保留 |
| `#26` | `TVPSystemUninit` 前 GC | 保留 |
| `#27` | `eTJSScriptError::GetTrace` 兼容 | 保留 |
| `#28` | `TJS_E_ACCESSDENYED` 时带 `[member=...]` | 保留 |
| `#29` | 跳过 uninit 诊断开关 | 保留 |
| `#30` | VM-only teardown 诊断开关 | 保留 |
| `#31` | `TVPBeginSystemSession` 里 `TVPAtExitInfos->clear()` | 保留（**下一步要在这里加清理**） |
| `#32` | `TVPInitDirectSound` 复位 `TVPDirectSoundShutdown` | 保留 |
| `#33`/`#34` | fetch 前 `git cat-file -e`；submodule 失败降级 WARN | 保留 |
| `#35` | `tTVPApplication::Run` 打点 | 保留 |
| `#36` | `TVPResetWindowSession()` 清窗口静态量（**消除 SIGSEGV**） | 保留 |
| `#37` | 吞掉 access-denied | **已回滚**（导致 KAG 重试死循环） |
| `#38`/`#38b` | System 指针落文件 | 保留 |
| `#39` | storage dump（`TVPOpenStream`） | **已回滚**（API 不匹配） |
| `#40` | storage 可见性探针 | 保留（后被 #42 取代） |
| `#41` | dump 调用插入 | **已回滚**（插入方式失败） |
| `#42` | storage dump（`LILAS_DUMP_ONCE` 门控） | 保留（归档成员读不出，仅诊断） |
| `#43` | tick 版 global 探针（被 #45 取代） | 保留 |
| `#44` | Run 版探针 | **已被 #45 取代** |
| `#45` | 文件版探针（`probe.txt`，每帧） | 保留 |
| `#46` | `SetPropertyDirect` 失败现场（`setfail.txt`） | **保留，核心诊断** |
| `#47` | 每会话一次 global 指纹（`dbgwin.txt`） | 保留 |
| `#48` | 失败点 DeleteMember + 重试 | **已回滚（留标记）**，导致 305 次自递归 |

### 11.2 Rust 引擎（`scripts/build_shinki_rust_engine_ios.sh`）

`E1` py3.10 语法降级 → `E2` iOS 进交叉白名单 → `E3` target 切换（设备/模拟器）→ `E4` `JAVA_HOME` → `E5` 架构感知校验 → `E6` py312 + `VCPKG_PYTHON3` → `E7` 离线安全 fetch → `E8` rustup 安装非致命 → `E9` 放宽 host 检查 → `E10` **siglus wgpu `required_limits: adapter.limits()`**（修 iOS 上 `max_inter_stage_shader_variables` 16>15 设备创建失败）。

---

## 12. Swift 代码地图（18 文件 / ~7.5k 行）

| 文件 | 职责 |
|---|---|
| `App/LilaSGalApp.swift` | 入口；`.task` 里跑模拟器钩子（自检/重扫） |
| `Engine/ShinkiEngineSession.swift` | ABI 调用核心：`load`（dlopen+dlsym）、`open`、`control`、`stop`、`evictAll`、帧轮询 |
| `Engine/EngineRegistry.swift` | 在 `Frameworks/` 里发现符合规范的引擎 framework |
| `Engine/GameSessionKeeper.swift` | 会话保活（keep/peek/take/drop） |
| `Player/PlayerContainerView.swift` | 播放器容器：启动引擎、渲染、`keepSessionForLater()`、`adoptKeptSessionIfAvailable()`、模拟器 loop/keepalive 钩子 |
| `UI/LibraryView.swift` | 游戏库（传 `adoptedSession:`） |
| `UI/SettingsView.swift` | 设置；「自动确认游戏提示」卡片（**UI 归 Neon，代码里有 `TODO(Neon)`**） |
| `Bridge/*` | Shinki ABI 的 C 结构体定义 |
| `Rust/lilas-core/ffi.rs` | 把 detector 暴露给 Swift |

---

## 13. 已知坑（按踩到频率排序）

1. **磁盘满**（最常见）：每个引擎 2~3 GB；满盘报错会伪装成 git/vcpkg/rustc 错误。
2. **Clash 自己退出** → VM 里 `Failed to connect to 127.0.0.1 port 17897` → vcpkg 拉不下来 → 引擎编译失败。构建前先 `curl` 探活。
3. **Metal Toolchain 丢失**（VM 重装/回滚后）→ App 编译报 `cannot execute tool 'metal'` → `xcodebuild -downloadComponent MetalToolchain`。
4. **spdlog 在某些 TU 里不进日志** → 诊断一律用 `FILE*`。
5. **补丁脚本的引号/锚点**：`build_krkr2_ios.sh` 里全是 python heredoc，改一次错一次会浪费半小时。一次性诊断建议**直接改 VM 缓存源码**（`~/.cache/shinki-krkr2-work/src/...`），跑完 `git checkout --` 还原，不要写进构建脚本。
6. **`dlclose` 不会真卸载含 ObjC 类的 framework** → 别指望「重载即重置状态」。
7. **模拟器每次 install 会新建容器**：savedata 路径变、游戏会重新弹首次提示（那是游戏自己的提示，不是 bug）。
8. **编码**：项目内 Markdown/记忆文件用 **UTF-8 无 BOM + CRLF**；PowerShell 追加时正文必须用单引号 here-string，否则反引号会被转义成控制字符。

---

## 14. 给接手的 AI 的工作纪律（硬规则）

1. **一次只动一个变量**。这条 bug 之所以拖这么久，就是因为反复「多点开花」地改探针，把自己的证据链搞乱。
2. **先取证，再改代码**。任何「我觉得是 X」都要先有一个能打印/落盘的观测点。
3. **不要重写上游引擎**（尤其 krkr2 十几万行 C++）。补丁只做最小侵入。
4. **不要用 spdlog 做诊断**（见 13.4）。
5. **一次性诊断直接改 VM 缓存源码**，验证完还原；只有「要长期保留的诊断/修复」才写进 `build_krkr2_ios.sh`。
6. **每次改动都记录**：`docs/DSH-CHANGELOG.md` 追加一条（做了什么/为什么/怎么验证/怎么回滚），`YiyiYimemory.md` 追加一条摘要。提交信息用 `[dsh]` 前缀并 push。
7. **报告要给证据**：说「修好了」之前，贴上 `open() OK` 与截图；说「支持某引擎」之前，对照 8 项验收表。
8. **临时文件只落 `D:\deepseekhs\YiyiYi\tmp\`**，不写 C 盘；不动 `exam\`、`oci-Yi\`。

---

## 15. 下一步路线（按性价比）

| 优先 | 任务 | 预期 |
|---|---|---|
| P0 | 在 `TVPBeginSystemSession()` 清理会话 2 上下文对象上的 `debugWindowEnabled` | krkr2 A2 → ✅，撤掉保活依赖 |
| P0 | krkr2 A3~A6 手测（存档/菜单/视频/字体） | 1.5/8 → 6/8 |
| P1 | 用真游戏验证 ethornell / rfvp / sena | 三个 0/8 → 起步 |
| P1 | RealLive / AVG32 / UK2 各一个真游戏（同属 siglus framework） | 最便宜的增量 |
| P2 | 把构建环境固化成镜像/快照（vcpkg+JDK+py312+Metal 一次装好） | 消灭「一晚上挂三次」 |
| P2 | ONS（onscripter 有成熟 C 实现，接 Shinki ABI 可行） | +1 引擎，游戏量大 |
| P3 | RenPy / YU-RIS / QLIE / NeXAS / Majiro / CMVS 等长尾 | 每个独立工程，按实际需求排 |

---

## 16. 参考资料

- 引擎上游：`Project-Shinkirou/{krkr2, siglus_rs, ethornell-rs, rfvp, sena-rs}`（`shinki` 分支）；原始作者 `xmoezzz/*`
- TJS2 反汇编/反编译：`xmoezzz/tjs2Decompiler`（Rust，`tjs2dec disasm <file.tjs>`）
- XP3 归档格式出处：引擎内 `cpp/core/archive/xp3/XP3Archive.cpp` 的 `Init()` / `FindChunk()`（本项目 `tools/xp3dump4.py` 就是照它实现的）
- 竞品参考：Aether（支持 24 个引擎，可对照其引擎名单规划长尾）

---

*本文档随项目演进；最新状态以 `docs/DSH-CHANGELOG.md` 末尾条目为准。*
