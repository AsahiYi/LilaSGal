# LilaSGal 合规引擎插件清单与接入规范

> **红线**：本目录下接入的任何引擎均不得包含 GPL / AGPL / 商业闭源音频库（如 FMOD）污染。

> [Muse 2026-12-11] 与 manifest / 实测不一致处（原文表格保留在下方，仅加此标注）：(1) 渲染模式——本表把 siglus / ethornell / fvp 标为 Native `CAMetalLayer`，`engines/manifest.json` 把 6 个引擎全标 `cpu_rgba8`，而 Swift 宿主实测所有已安装引擎都走 cpu_rgba8 的 Metal 纹理上传（见 ios/LilaSGal/Player/PlayerContainerView.swift 的 [Muse 2026-12-11] 注释），以实测为准；(2) krkr 许可证——本表写 "BSD-like"，manifest 写 `(MIT OR Apache-2.0) AND LicenseRef-KiriKiri2`，以 manifest 为准；(3) 引擎 ID——本表把 `reallive` 与 `tyrano` 列为独立 Stage 1 引擎，manifest 里没有这两个条目（RealLive 由 siglus framework 覆盖；Tyrano 只有 WKWebView 容器，未接入）；softpal 上游本表写 `xmoezzz/softpal-rs`，manifest 的 repo 是 `Project-Shinkirou/sena-rs`（fork 关系，命名不一致）。
>
> [Muse 2026-12-11] 更正（任务 4，render_mode 统一）：上条 (1) 已落地——本表 siglus / ethornell / fvp 三行由 Native `CAMetalLayer` 改为 CPU `RGBA8` -> Metal（旧值见本行上方原文标注，不删除）；detector（`rust/lilas-core/src/detector.rs` 的 engine_meta）与 manifest.json、Swift 宿主（`ios/LilaSGal/Models/GameItem.swift` 的注释）已同步为 cpu_rgba8。未改：`flash`（Stage 3 未接入、无宿主接线）、`mages`（Stage 3 未接入）两行的 Native 记载仍是旧台账说法，未核实；krkr 的 BSD-like 许可证写法未动（仍以 manifest 为准）。

## 1. 引擎分阶段合规台账

| 阶段 | 引擎 ID | 覆盖格式 | 选定上游仓库 | 许可证 | 渲染模式 |
|---|---|---|---|---|---|
| Stage 1 | `ethornell` | BGI / Ethornell | `xmoezzz/ethornell-rs` | MPL-2.0 | CPU `RGBA8` -> Metal |
| Stage 1 | `siglus` | SiglusEngine | `xmoezzz/siglus_rs` | MPL-2.0 | CPU `RGBA8` -> Metal |
| Stage 1 | `reallive` | RealLive / AVG32 / UK2 | `xmoezzz/siglus_rs` | MPL-2.0 | CPU `RGBA8` -> Metal |
| Stage 1 | `softpal` | SoftPAL | `xmoezzz/softpal-rs` | MPL-2.0 | CPU `RGBA8` -> Metal |
| Stage 1 | `fvp` | FVP | `xmoezzz/rfvp` | MPL-2.0 | CPU `RGBA8` -> Metal |
| Stage 1 | `tyrano` | TyranoScript | iOS `WKWebView` | MIT | WebView |
| Stage 2 | `krkr` | KiriKiri 2 / Z (`.xp3`) | `Project-Shinkirou/krkr2` (`2468785842/krkr2`) | BSD-like | CPU `RGBA8` / Metal |
| Stage 3 | `cmvs` | CMVS / CVNS | `Project-Shinkirou/shinki-emu-cmvs` | MIT / Apache-2.0 | CPU `RGBA8` -> Metal |
| Stage 3 | `musica` | Musica (minori) | `Project-Shinkirou/shinki-emu-musica` | MIT / Apache-2.0 | CPU `RGBA8` -> Metal |
| Stage 3 | `artemis` | Artemis | `Alphaly2K/art3m1s-core` | MPL-2.0 | CPU `RGBA8` -> Metal |
| Stage 3 | `flash` | Flash (`.swf`) | `ruffle-rs/ruffle` | MIT / Apache-2.0 | Native `CAMetalLayer` |
| Stage 3 | `mages` | MAGES. / 5pb. | `CommitteeOfZero/impacto` | ISC | Native / Metal |
| Stage 3 | `n2system` | Nitro+ N2System | `CommitteeOfZero/nitrosharp` / `CrySirror` | MIT / MPL-2.0 | CPU `RGBA8` -> Metal |
| Stage 3 | `leaf` | Leaf / WA2 | `Project-Shinkirou/shinki-leaf` | MIT | CPU `RGBA8` -> Metal |
| Stage 3 | `crysirror` | ONS / System4 / AdvHD / CatSystem2 / Majiro / QLIE / ExHIBIT 等 | `xmoezzz/CrySirror` | MPL-2.0 | CPU `RGBA8` -> Metal |

## 2. 嵌入式 Framework 打包约定

每个引擎独立编译后产物放入 `ios/Frameworks/<EngineName>.framework`（仅本地/CI 构建期生成，不提交二进制进 Git）：
- 编译目标：`aarch64-apple-ios`（真机）或 `aarch64-apple-ios-sim`（模拟器）。
- 所有内部非 ABI 符号开启隐藏可见性，仅导出标准插件入口符号，彻底杜绝跨引擎符号碰撞。
- 若对 MPL-2.0 引擎源码做了任何修改，须在对应引擎的 `MODIFICATIONS.md` 及公开补丁仓库中保留修改记录以满足 MPL-2.0 文件级义务。
