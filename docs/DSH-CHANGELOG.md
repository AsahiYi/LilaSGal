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
