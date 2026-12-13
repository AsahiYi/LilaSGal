# AriaS by LilaS

AriaS（原 LilaSGal）是原生 iOS / iPadOS 多引擎视觉小说启动器（SwiftUI + Metal 外壳 · Rust 核心底座 · 隔离动态库引擎架构 · 严格零 GPL 合规）。

👉 **下载最新及历史构建 IPA**：前往 [GitHub Releases](https://github.com/AsahiYi/LilaSGal/releases)（`latest-dev` 始终指向最新包，每次构建同时留存独立归档版本）。

---

## 核心特性

- **极致原生体验**：纯原生 SwiftUI + Metal 上屏（最低支持 iOS 17.0，在 iOS 26+ 自动启用 Liquid Glass 液态玻璃效果），支持 60/15Hz 自适应节能调频与全屏手势坐标精确映射。
- **自研 Rust 核心（`rust/lilas-core`）**：高速扫描游戏目录、自动识别主流视觉小说引擎、编码/封面提取、存档快照与 `startup.tjs` 自检补全，通过统一 C ABI 供 Swift 调用。
- **隔离式多引擎架构**：不强求单一语言，每个引擎选用最适配的合规实现（Rust / C++ / 原生 `WKWebView`），独立编译为随包签名的 `.framework`，遵循统一 **Shinki ABI v3** 按需 `dlopen` 加载，彻底隔离符号冲突，兼容 SideStore / LiveContainer 自签与 App Store 分发。
- **严格零 GPL / AGPL / FMOD / JIT**：主线仅使用 MIT / Apache-2.0 / BSD / ISC / MPL-2.0 / `LicenseRef-KiriKiri2` 协议或洁净室独立实现。

---

## 已内置引擎与路线图（Roadmap）

### 当前已内置（随 IPA 打包的 5 个零 GPL 引擎）

| 引擎 | 对应视觉小说生态 | 实现语言 | 协议 |
| --- | --- | --- | --- |
| `krkr2` | KiriKiri2 / Z（柚子社及大量商业作） | C++（NEON 软渲染 → Metal） | `LicenseRef-KiriKiri2` |
| `siglus_rs` | SiglusEngine / RealLive / AVG32 / UK2 | Rust | `MPL-2.0` |
| `ethornell_rs` | BGI / Ethornell | Rust | `MPL-2.0` |
| `rfvp` | FVP / Favorite | Rust | `MPL-2.0` |
| `sena_rs` | SoftPAL | Rust | `MPL-2.0` |

### 分阶段计划

- **Phase 0（当前）**：完成 `krkr2` 真机渲染、音频、存读档与退出重进全流程闭环。
- **Phase 1**：对已内置的 4 个纯 Rust 引擎（`siglus_rs` / `ethornell_rs` / `rfvp` / `sena_rs`）逐个完成真机冒烟与体验加固。
- **Phase 2（快速扩容）**：依次接入现成零 GPL 引擎 `Musica`（minori）、`CMVS / CVNS`、`TyranoScript`（原生 `WKWebView`）、**洁净室纯 Rust `NScripter / ONS` 核心**、`Ruffle`（Flash / `.swf`）、`ADV32`、`Lucifen`。
  > [Muse 2026-12-11] 已过时：其中 ONS 一句与 2026-12-09/12-10 的实际决策冲突——实际定的是路线 A：fork GPL 的 ONScripter-Yuri/Jh + 写 Shinki ABI shim，并履行独立 framework + 源码公开 + 随包 GPL 文本三条件（见 docs/ONS-PLAN.md §2、docs/QK-ROADMAP.md §0、engines/manifest.json 的 ons 条目 license_exception:true）。“洁净室纯 Rust”与“fork GPL 上游”是两条不同的路，以 ONS-PLAN 为准。原文保留，仅加此标注。
- **Phase 3（进阶适配）**：攻克 iOS 静态依赖，接入 `Artemis`（`art3m1s-core` + FFmpeg）、`MAGES.`（`impacto`）、`N2System`、`Leaf / WA2`。
- **Phase 4（长期进阶）**：按公开规格推进洁净室 `Majiro`、`AliceSoft System3 / 3.5 / 4` 及评估 `Ren'Py`。

---

## 目录结构

```text
LilaSGal/
├─ engines/manifest.json               # 零 GPL 引擎版本锁定清单
├─ rust/lilas-core/                    # 自研 Rust 核心底座（detector / tools / ffi）
├─ ios/LilaSGal/                       # 原生 SwiftUI + Metal 应用外壳
├─ scripts/
│  ├─ build_krkr2_ios.sh               # 构建并打补丁打包 krkr2.framework
│  ├─ build_shinki_rust_engine_ios.sh  # 构建纯 Rust Shinki ABI v3 引擎
│  ├─ build_rust_ios.sh                # 编译 lilas-core 为 LilaSCore.xcframework
│  └─ build_ipa_macos.sh               # XcodeGen + xcodebuild 组装 unsigned IPA
└─ .github/workflows/                  # 云端自动化构建与 Releases 归档流水线
```

## 构建与安装

- **直接安装**：在 [Releases](https://github.com/AsahiYi/LilaSGal/releases) 下载 `AriaS-<版本>-unsigned.ipa`，使用 SideStore / AltStore / LiveContainer 自签安装。
- **云端构建**：推送代码或在 Actions 手动触发 `Build iOS Unsigned IPA`，自动产出最新包并归档至 Releases。
