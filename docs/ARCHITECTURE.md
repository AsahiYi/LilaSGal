# LilaSGal 总体架构与合规定案书（v1.0）

## 1. 设计目标与硬红线

1. **产品定位**：打造原生 iOS 26 质感、全能多引擎、面向中文汉化硬盘版体验优化的旗舰级 Galgame 启动器。
2. **协议合规红线（严格零 GPL / AGPL）**：
   - `LilaSGal` 外壳与 `lilas-core` 内核 100% 干净自研（Clean-room），禁止复制任何 GPL / AGPL 项目源码。
   - 接入的第三方开源引擎严格限定在 **MIT / Apache-2.0 / BSD / ISC / MPL-2.0** 协议范围内（MPL-2.0 文件级开源，仅当修改引擎自身源文件时公开对应引擎修改文件，主外壳保持完全独立可闭源）。
   - 所有依赖必须支持零 JIT 运行（兼容免费 Apple ID 自签、SideStore、LiveContainer、TestFlight 与 App Store）。
3. **跨环境兼容**：
   - `IPHONEOS_DEPLOYMENT_TARGET = 17.0`；iOS 26 专属特性（如 Liquid Glass）一律通过 `if #available(iOS 26.0, *)` 渐进启用，保证在 Xcode 16（GitHub Actions）与 Xcode 26.5（本地 macOS VM）双环境 0 报错编译。

---

## 2. 三层极简隔离架构

```text
┌─────────────────────────────────────────────────────────────────────────┐
│  Layer 1: Native iOS Shell (SwiftUI + UIKit + Metal + WKWebView)        │
│  - 游戏库卡片/列表、原地文件夹授权 (Security-Scoped Bookmarks)           │
│  - 内置纯 Swift ZIP 导入解压（防路径穿越）、编码/字体/补丁配置            │
│  - 三模播放容器：Native CAMetalLayer / Metal RGBA 画布 / WKWebView       │
│  - 全屏极简手势：单点推进、双指右键、双指滑动历史、三指呼出启动器菜单      │
└────────────────────────────────────┬────────────────────────────────────┘
                                     │ 唯一 C ABI: lilas_core.h
┌────────────────────────────────────▼────────────────────────────────────┐
│  Layer 2: Unified Rust Core (LilaSCore.xcframework, 纯 std 零依赖)      │
│  - 20+ 主流视觉小说引擎有界 I/O 二进制目录探测器                          │
│  - 自动抓封面候选项、默认编码推断、KiriKiri startup.tjs 自检与安全修补    │
│  - 存档目录原子化快照备份与恢复                                          │
└────────────────────────────────────┬────────────────────────────────────┘
                                     │ 随包签名嵌入式框架 (App.app/Frameworks/)
┌────────────────────────────────────▼────────────────────────────────────┐
│  Layer 3: Isolated Engine Frameworks (零符号冲突、按需加载)              │
│  - Stage 1: ethornell-rs / siglus_rs / softpal-rs / rfvp / WKWebView    │
│  - Stage 2: krkr2 (BSD 自由许可)                                         │
│  - Stage 3: cmvs / musica / art3m1s / ruffle / impacto / CrySirror      │
└─────────────────────────────────────────────────────────────────────────┘
```

### 为什么引擎采用「独立嵌入式 `.framework`」而非单一大静态库？
- 不同 Rust/C++ 引擎锁定的底层依赖（`wgpu`、`cpal`、`freetype`、`zlib`、`libpng` 等）版本不同，强行合编进单一 `.a` 极易产生符号冲突与依赖地狱。
- iOS 官方（App Store 与自签）完全支持 App 包内随主程序一起签名的嵌入式动态 `.framework`；隔离后彻底消除符号碰撞，且未启动引擎时不占用常驻内存。

---

## 3. 三模画面宿主契约

通过核验目标开源引擎的真实 iOS 接口，播放器支持三种渲染通道：

| 模式 | 枚举值 | 适用引擎 | 说明 |
|---|---|---|---|
| **Mode A：原生视图直借** | `LILAS_RENDER_NATIVE_VIEW` | `ethornell-rs`、`siglus_rs`(Siglus)、`rfvp` | 宿主借出带 `CAMetalLayer` 的 `UIView*`，引擎内部 `wgpu` 直绘，音频由引擎内部输出 |
| **Mode B：CPU RGBA8 像素上传** | `LILAS_RENDER_CPU_RGBA8` | `siglus_rs`(RealLive/AVG32/UK2)、`softpal-rs`、`krkr2`、`cmvs` | 引擎输出 `RGBA8` 像素缓冲，由宿主 `MetalFrameView` 上传 GPU 纹理并负责等比缩放及二期超分滤镜（MetalFX / Anime4K） |
| **Mode C：系统网页容器** | `LILAS_RENDER_WEBVIEW` | `TyranoScript` | 宿主直接以隔离 `WKWebView` 托管本地 HTML5 项目，零额外包体开销 |

---

## 4. 四阶段实施路线图

- **阶段 0（当前）**：工程骨架、Rust `lilas-core`（20+ 引擎探测 + 存档备份 + `startup.tjs` 修补）、SwiftUI 原生壳（游戏库、原地/ZIP 导入、中文编码与字体配置、三模播放容器、全屏手势）、XcodeGen 与 Actions/本地 VM 双构建流水线，打出首个可装机验证的 `.ipa`。
- **阶段 1**：接入本机已有源码且自带 iOS 接口的合规引擎：`ethornell-rs`（BGI）、`siglus_rs`（Siglus/RealLive/AVG32/UK2）、`softpal-rs`（SoftPAL）、`rfvp`（FVP）以及 `TyranoScript`（WKWebView），一次贯通 8 种格式。
- **阶段 2**：接入 BSD 许可的 `Project-Shinkirou/krkr2`，补齐 `.xp3`、中文字体、补丁目录覆盖与自动修 `startup.tjs`，拿下市占率最高的 KiriKiri 系作品。
- **阶段 3**：持续扩军 `CMVS` / `Musica` / `Artemis` / `Ruffle(Flash)` / `MAGES(impacto)` / `CrySirror(ONS/System4/AdvHD/CatSystem2/Majiro/QLIE/ExHIBIT)`，同步上线 **MetalFX/Anime4K 超分、VNDB/Bangumi 图鉴刮削、Wi-Fi 传游戏、iCloud 存档同步**。
