# ONS（NScripter / ONScripter）接入方案 · 开工记录

> 2026-12-10 · 作者：DSH（苏苏）· 状态：**开工（骨架已落地，未编译）**
> 本文件是 ONS 接入的第一步：把边界、许可证义务、技术路线和验收写死，避免后面边做边改口径。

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
