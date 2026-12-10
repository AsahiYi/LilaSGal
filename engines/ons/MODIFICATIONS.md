<!-- [Muse 2026-12-11] 新建，依据：docs/ONS-PLAN.md §1 第 2 条（改动写成 .patch 并公开）与 §5（MODIFICATIONS.md 记录改动）。
     本文件是 LilaONS 对上游 Onscripter-Yuri 的全部改动记录；现在只有选型记录，零代码改动。 -->

# LilaONS — Modifications to Upstream

> Upstream: [YuriSizuku/OnscripterYuri](https://github.com/YuriSizuku/OnscripterYuri)
> Upstream commit pinned: `c8d053c1af1e80900974ee184d645b1bdf03bc74` (2026-11-21)
> License: GPL-2.0-or-later. Every change below is published here and in
> the Project-Shinkirou/LilaONS fork once it exists (see NOTICE).
> The fork does not exist yet (2026-12-11); until then this file lives in
> the LilaSGal repo under `engines/ons/` and records intent + skeleton
> work, not fork commits. Never write a commit hash here that was not
> actually created in the fork.

## 记录格式（每条改动照此填，缺一不可）

| 字段 | 说明 |
|---|---|
| 日期 | YYYY-MM-DD |
| 作者 | 改动人 |
| 上游基线 | 上游 commit（改动基于哪个版本） |
| 改动文件 | 相对 fork 根目录的路径列表 |
| 原因 | 为什么必须改（不要只写“改了什么”） |
| 补丁 | `.patch` 文件在 fork 中的路径，或 “未生成 patch（原因）” |
| 回滚 | 如何撤销（`git revert <commit>` / 删除某文件 / 恢复某开关） |
| 验证 | 在哪台机器 / 哪个目标上验证过（`aarch64-apple-ios` / 模拟器 / 未验证） |

模板：

```markdown
### YYYY-MM-DD — 一句话标题
- 作者：
- 上游基线：
- 改动文件：
- 原因：
- 补丁：
- 回滚：
- 验证：
```

## 改动记录

### 2026-12-11 — 选型记录：上游定为 Onscripter-Yuri（无代码改动）
- 作者：Muse
- 上游基线：`c8d053c1af1e80900974ee184d645b1bdf03bc74`（2026-11-21）
- 改动文件：（无）
- 原因：三方比选（见 docs/ONS-PLAN.md §7）：Yuri 是唯一仍在维护的分叉
  （2026-11-21 仍有提交；Jh 的 GitHub 镜像只有 2 个提交、原 Bitbucket 已 404；
  Ogapee 原版最后提交 2024-01-22 且无 Android/web/libretro 工作）。
  Yuri 有单一根 CMakeLists.txt、Android shared-lib 配置（iOS framework 的
  最近模板）、libretro 端口（已证明 SDL 可以被桩层替换）、GBK 默认编码
  （对中文游戏友好）。许可证三方均为 GPL-2.0，选型不改变许可证义务。
- 补丁：无（未改代码）
- 回滚：不适用
- 验证：上游真实布局已通过 2026-12-11 的浅 clone 检查
  （`~/workspace/ons-upstream-check/yuri`，检查用临时目录，不提交进仓库）：
  根 CMakeLists.txt、src/onsyuri/ 约 35 个 .cpp、renderer/gles_renderer.cpp、
  src/onsyuri_libretro/（SDL_libretro.c 桩层）、vcpkg.json
  （sdl2 2.26.3 / sdl2-ttf / sdl2-image / sdl2-mixer / lua 5.4.4 / bzip2 /
  libjpeg-turbo / libogg）。无 iOS 构建目标：config_platform 只有
  Linux / Windows / Emscripten / Android / Darwin（macOS 桌面），iOS 需新增
  config_ios。`#if defined(IOS)` 代码引用了仓库里不存在的 ObjC 辅助文件
  （DataCopier / DataDownloader / ScriptSelector / MoviePlayer），上游 iOS
  目前不可直接编译。

### 2026-12-11 — 骨架：Shinki ABI v3 shim + 构建脚本（未接上游，待 fork）
- 作者：Muse
- 上游基线：`c8d053c1af1e80900974ee184d645b1bdf03bc74`（仅作 pin 记录，未改上游文件）
- 改动文件（LilaSGal 仓库内骨架，待移入 fork）：
  - `engines/ons/shim/shinki_ons_shim.h`（新建）
  - `engines/ons/shim/shinki_ons_shim.cpp`（新建）
  - `engines/ons/shim/lilaons_host.h`（新建：SDL 桩层 ↔ shim 的宿主回调接口定义）
  - `scripts/build_ons_ios.sh`（骨架改写：真实步骤 + TODO 门，见文件内注释）
  - `engines/ons/LICENSES/GPL-2.0.txt`（新建：gnu.org 官方文本，17984 字节）
  - `engines/ons/NOTICE`（新建）
  - `engines/ons/README.md`（新建）
  - `docs/ONS-PLAN.md §7`（新增进展记录）
  - `engines/manifest.json` ons 条目（补 `upstream_repo` / `upstream_commit`；`commit` 仍为 `PENDING`，`enabled` 仍为 `false`）
- 原因：先把 ABI 边界和 GPL 合规文件定死，再动上游代码，避免边做边改口径。
  shim 在未定义 `LILAONS_HAVE_ONS` 时不链接任何上游符号，`open()` 明确返回
  `CORE_ERROR`（`lilaons.not_linked`），不假装能跑。
- 补丁：无（骨架文件在 LilaSGal 仓库内，移入 fork 时再生成 patch）
- 回滚：`git revert` 本次提交即可；骨架与宿主零接线，删除 `engines/ons/` 不影响任何引擎
- 验证：Linux 自检——`g++ -std=c++17 -fsyntax-only` 通过 shim（见提交说明）；
  iOS 编译未验证（Linux 上无 Xcode，见 build 脚本 phase 4 TODO）。
