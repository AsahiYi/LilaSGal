# LilaSGal

原生 iOS / iPadOS 多引擎 Galgame 启动器（SwiftUI + Metal 外壳 · Rust 精简内核 · 零 GPL 合规架构）。

## 核心定位

- **极致原生体验**：采用 SwiftUI + Metal 原生外壳（最低支持 iOS 17.0，在 iOS 26+ 自动启用 Liquid Glass 液态玻璃质感）。
- **精简安全内核**：`rust/lilas-core` 采用纯标准库 Rust 编写，零第三方依赖，提供 20+ 主流视觉小说引擎二进制高速识别、安全存档快照、KiriKiri `startup.tjs` 自检与修补、统一 C ABI（`lilas_core.h`）。
- **防冲突插件化架构**：各合规开源引擎独立编译为随包签名的嵌入式 `.framework`，彻底隔离底层 C/C++/Rust 符号冲突，按需加载、100% 兼容 SideStore 自签、LiveContainer、TestFlight 与 App Store。
- **严格零 GPL / AGPL**：只做净室设计与实现，引擎核心严格限定 MIT / Apache-2.0 / BSD / ISC / MPL-2.0 协议。

## 目录结构

```text
LilaSGal/
├─ docs/ARCHITECTURE.md                # 总体架构、协议合规台账与四阶段路线图
├─ engines/README.md                   # 合规引擎清单与嵌入式 Framework 接入规范
├─ rust/                               # Rust 核心底座（产出 LilaSCore.xcframework）
│  ├─ Cargo.toml
│  └─ lilas-core/
│     ├─ include/lilas_core.h          # 统一 C ABI v1（核心服务 + 三模引擎宿主契约）
│     └─ src/                          # detector / tools / ffi
├─ ios/                                # 原生 SwiftUI + Metal 极薄外壳
│  ├─ project.yml                      # XcodeGen 工程描述
│  └─ LilaSGal/                        # App / UI / Models / Services / Player / Bridge
├─ scripts/
│  ├─ build_rust_ios.sh                # 编译 Rust 静态库并打包 LilaSCore.xcframework
│  └─ build_ipa_local_vm.ps1           # Windows 通过 SSH 联动本地 macOS VM 一键出 .ipa
└─ .github/workflows/build-ios-ipa.yml # GitHub Actions 云端一键出 unsigned .ipa
```

## 快速构建

- **云端构建**：将仓库推送到 GitHub 后，手动触发 Actions 中的 `Build iOS Unsigned IPA` 即可下载 `LilaSGal-unsigned.ipa`。
- **本地 macOS VM 构建**：在 Windows PowerShell 运行 `.\scripts\build_ipa_local_vm.ps1`（需先启动 `E:\Data\reims-go` macOS 虚拟机）。
