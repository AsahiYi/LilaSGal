# 游戏回归库台账（TEST-GAMES）

> [Muse 2026-12-11] 新建。依据：docs/QK-ROADMAP.md §5「游戏回归库：每个引擎 1–3 款，记录在 docs/TEST-GAMES.md（只记名字和版本，游戏本身不进仓库）」。
> 纪律：只记游戏名、引擎、版本/来源渠道，**不记盗版来源，不放游戏文件**。
> 没有真机/模拟器实测证据的项一律写「未验证」，不编任何已测试的游戏。
> detector 识别测试（见 docs/ENGINE-ACCEPTANCE.md §2b）只证明“给定目录特征能识别出引擎”，**不证明 A1–A8**。

## 已有真游戏（3 款，游戏文件均不在仓库）

| 游戏 | 引擎 | 版本 / 来源渠道 | 状态 | 证据 |
|---|---|---|---|---|
| CafeStella（星光咖啡馆与死神之蝶） | krkr2 | KR 官中 | 模拟器 A1/A2/A6（标题画面）/A8 已验证（2026-12-11 LOOP5 6/6、kill -9 重进）；A3/A4/A5/A7 未测 | LilaSGalmemory.md §15.10–§15.11、§15.15；早期证据包 `docs/evidence/2026-12-11-reentry/`（分支 `evidence/krkr2-reentry-20261211`，commit `08d3b0a`） |
| 天使纷扰 | krkr2 | Yi 真机持有 | 真机 A1/A2/A3/A6 已验证（0.2.4 重进/存档/对话正常，2026-12-11 Yi 确认）；A4/A5/A7/A8 未测 | LilaSGalmemory.md §15.13–§15.14；真机日志定位 #76 |
| 妹调教日记 | ONS（LilaONS） | Yi 电脑持有（0.txt + arc.nsa，约 710MB） | 模拟器冒烟 A1/A2（标题画面、START、对话推进、同进程重进，2026-12-11）；0.2.6 音频链路模拟器统计验证（非零采样占比 57.38%、peak=12800、queue_running=1）；Yi 真机测 0.2.6 有声但卡顿、日志不可见，0.2.7 已修待真机确认；真机横屏、存读档未测 | LilaSGalmemory.md §15.15、§15.17、§15.18；detector 识别 `onscripter` |

## 还缺的真游戏（待填项，全部未验证）

> 依据：docs/ENGINE-ACCEPTANCE.md §2b「还缺什么」列。每一行都是一项待办：拿到游戏后按 A1–A8 逐项填表，证据进对应引擎的验收行。

| 引擎 | 需要的真游戏（目录特征） | 状态 |
|---|---|---|
| Siglus（siglus_rs） | 1 款真 Siglus 游戏（带 `Scene.pck` 或 `Gameexe.ini + Scene/*.x` 的目录） | 未验证：无游戏，A1–A8 全未验证 |
| RealLive / AVG32 / UK2（siglus_rs） | 1 款真 RealLive/AVG32/UK2 游戏（带 `Gameexe.ini + Seen.txt + 若干 .pdt`） | 未验证：无游戏，A1–A8 全未验证 |
| BGI（ethornell_rs） | 1 款真 BGI 游戏（带 `.arc` 归档的目录） | 未验证：无游戏，A1–A8 全未验证 |
| FVP（rfvp） | 1 款真 FVP 游戏（带 `.hcb` / `.bch` 的目录） | 未验证：无游戏，A1–A8 全未验证 |
| SoftPAL（sena_rs） | 1 款真 SoftPAL 游戏（带 `PAC ` 魔数 `.pac` 或 `script.src` 的目录） | 未验证：无游戏，A1–A8 全未验证 |
| krkr2（补充回归） | M3 要求 2–3 款不同年代的 krkr 游戏做回归（KAG3 老游戏、krkrz 新游戏；已有 CafeStella + 天使纷扰，见上表） | 未验证：其他年代 krkr 游戏仍缺，插件重/视频重游戏未测 |
| ONS（补充回归） | 更多 NScripter 游戏（nscript.dat 加密脚本、movie 视频等变体） | 未验证：仅 1 款冒烟，真机与存读档待测 |
| TyranoScript（WKWebView） | 1 款真 TyranoScript 游戏（容器已有，未测） | 未验证：无游戏，A1–A8 全未验证 |

## 填表规则

1. 新游戏入库只加一行：游戏名、引擎、版本/来源渠道、状态（默认全未验证）。
2. 每项 A1–A8 通过必须附截图或日志证据（路径或 commit），否则保持「未验证」。
3. 游戏文件本身永远不进仓库；来源渠道只写合法持有渠道，不写下载链接。

## 2026-12-18 租用 Mac 模拟器实测（AriaS 0.3.3 (34) / arm64 模拟器 / siglus_rs）

> 环境：租用 Mac M4 16GB，macOS 27.2.1 (26B131)，Xcode 27.2，iPhone 17 模拟器（iOS 27.2）；App 由仓库源码 0.3.3 (34) 编译，只编入 `siglus_rs.framework`（其余 8 引擎未编，轻量路线）。截图存主控机 `D:\deepseekhs\YiyiYi\tmp\arias_mac_test\`（不进仓库）。

| 游戏 | 引擎 | 状态 | 证据 |
|---|---|---|---|
| CLANNAD（SiglusEngine Steam 中文版） | siglus_rs | 模拟器实测通过「标题→正文」：VM/Mac 副本改名 `GameexeZH.dat→Gameexe.dat`、`SceneZH.pck→Scene.pck` 后 detector `siglus` 100（entry `Scene.pck`）、`open() OK raster=1280x960`；标题菜单 NEW GAME/LOAD/CONFIG/STAFF/EXIT 正常，`LILAS_SIM_AUTO_SCRIPT` burst 连击进入正文显示日文「そう、雪だ。」，日志 0 error/panic；**中文补丁未生效（待查：`SteamConfig.ini` Language=schinese、`dat/*.dbs`）**。A3/A4/A5/A7 存读档/菜单/视频/分辨率未测 | 截图 `CLANNAD_a.png`、`CLANNAD_b.png`（Mac `/Users/chuzu/SimGames/_shots/`） |
| WHITE ALBUM 2（PC，`WA2.exe` + `.pak`） | detector `leaf` / `Leaf / WA2` | **不兼容（无引擎框架）**：EngineRegistry 无 leaf→framework 映射，仅以 `ck-gal.pak`（KCAP 头）入库即显示占位页「Mode B · Metal 帧画布 / WHITE ALBUM 2 / Leaf / WA2 / 此包暂未内置 Leaf / WA2 引擎框架」；整包无意义 | 截图 `WA2_placeholder.png` |
| Summer Pockets REFLECTION BLUE（PC 标准版） | siglus_rs | **未通过（未验证）**：detector `siglus` 100（entry `Scene.pck`）。原始 `Gameexe.dat`（MD5 与原件一致）启动报 `[SHINKI_EMU_SIGLUS_ENGINE] failed to decode Gameexe.dat as plaintext or (xor/lzss) wrapped text`；把 `Gameexe.chs` 换作 `Gameexe.dat` 后可过解码，但因数据不全报 `BGM file not found for regist name bgm15 … bgm/BGM15.owp`（`bgm/` 未传、`g00` 5.3GB 仅到 61MB：OCI↔Mac 隧道丢包 ~18%、速率 ~0.1MB/s，租期内传不完）→ 待完整数据重测 | 截图 `SPRB_partial_test.png`、`SPRB_chs_test.png`、`SPRB_bgm15stub.png`（临时用 bgm01 顶替 bgm15 后下一步报缺 bgm32，确认是数据不全） |
### 21:45 VM 完整数据复测（AriaS 0.3.2 (33) / VM iPhone 17 iOS 26.5 / siglus_rs 模拟器版）

- 环境：本机 macOS VM（macOS 26.7.1，Xcode 26.5），iPhone 17 模拟器；`/Volumes/Build/SimGames/SPRB-PC` 完整 12G（`Gameexe.dat` MD5 `6c81a6…`、`Gameexe.chs` `e6ad13…`、`Scene.pck` `3899…` 均与原件一致）；library 条 `Summer Pockets REFLECTION BLUE (PC)` → `siglus` / `Scene.pck` / `/Volumes/Build/SimGames/SPRB-PC`。
- **原版 `Gameexe.dat`（不换）：VM 上可正常解码**——日志 `no usable Siglus EXE key configured … attempting automatic resource recovery` → `recovered and hard-validated a Siglus EXE key` → 写入 `SPRB-PC/key.toml`；`open() OK raster=1920x1080`，正常渲染开场文字「太陽はそんな毎日を、まぶしく照らし続けてくれた」（截图 `orig_after40_rot.png`），约 2.5 分钟后 `Session state -> FAILED: [SHINKI_EMU_SIGLUS_READBACK_TIMEOUT] native frame readback exceeded five seconds`（错误页 `t2_rot.png`）。
- 原版 + 自动点击脚本（`click:40/46/52/58/66/76/90/105/120` 中心点）：同样 `open() OK`、渲染开场文字后约 35 秒报 `[SHINKI_EMU_SIGLUS_READBACK_TIMEOUT] native frame readback exceeded five seconds`，随后 `input() FAILED kind=2/3 status=6`（`orig_click_65_rot.png`），未进入标题菜单/正文。
- **换 `Gameexe.chs` → `Gameexe.dat`**：同样 `open() OK raster=1920x1080`、无解码错误，渲染开场日文文字「家族と」/「ただ、あの日、まぶたに感じたまぶしさだけは、覚えている」（`chs_40_rot.png`、`chs_75_rot.png`），约 2.5 分钟后同样 `[SHINKI_EMU_SIGLUS_READBACK_TIMEOUT] native frame readback exceeded five seconds`（`chs.log`）；另有一条非致命告警 `configured font "黑体" was not found; using fallback …/dat/font01.ttf`。
- **结论：完整数据下能解码并渲染开场文字，但未到达标题/正文，卡在 `SIGLUS_READBACK_TIMEOUT`（native frame readback exceeded five seconds）**；不是缺 BGM、也不是 Gameexe 解码问题。Mac 租机上的原版 `Gameexe.dat` 解码失败在 VM 未复现（VM 自动恢复 EXE key 后原版也可解码）。
- 测完已还原 `Gameexe.dat`（MD5 回到 `6c81a6…`，`Gameexe.dat.orig` 已删除），VM 副本新增 `SPRB-PC/key.toml`（引擎自动写入，保留）。截图/日志存 `D:\deepseekhs\YiyiYi\tmp\arias_vm_sprb\`：`orig_gameexe.png/.log`、`orig_after40_rot.png`、`orig_later_rot.png`、`t2_rot.png`、`orig_click_65_rot.png`、`orig_click.log`、`chs_40_rot.png`、`chs_55_rot.png`、`chs_75_rot.png`、`chs_now_rot.png`、`chs.log`。
### 22:40 VM 复测：定位并修复 `SHINKI_EMU_SIGLUS_READBACK_TIMEOUT`（siglus_rs x86_64 模拟器框架重编）

- **根因**：`siglus_rs` 源码 `shinki/shinki-emu-siglus_rs/src/frames.rs` 的 `Readback::poll()` 在函数开头就先判 5 秒 deadline（`self.deadline = now + 5s` 在 reserve slot 时设定），之后才调 `renderer.poll_frame_rgba(pixels)`。VM 模拟器上引擎 `host.step(0)` 单次可耗时数十至上百秒（日志 `820.287` 帧 60 → `965.751` timeout 期间无任何日志，引擎正在加载标题画面资源）；等 step 返回时 5 秒窗口已过，`poll()` 在调 `poll_frame_rgba` **之前** 就报了 `SHINKI_EMU_SIGLUS_READBACK_TIMEOUT`，即使 GPU map 已经完成。并非 GPU 5 秒内完不成：前 60 帧 3 秒内就正常输出了。
- **修复（最小改动）**：把 deadline 检查从 `poll()` 开头移到 `poll_frame_rgba(pixels)` 返回 `None`（仍未完成）的分支里——先查完成态再判超时。补丁 `patches/siglus/0011-frames-readback-deadline.patch`；构建脚本 `scripts/build_shinki_rust_engine_ios.sh` 新增 `DSH-PATCH-SIGLUS-READBACK` 块（`git apply --check` 幂等校验后应用，锚点已在新版 core-ci.py 之外单独判断）。
- **重编**：VM 上取 pin `3cdd4a84…` 的 siglus_rs 源码（`/Volumes/Build/siglus_rs_src/src`；vendor/kira 用公开 tesselode/kira pin `2a2be6ed…`，cpal URL 改 `RustAudio/cpal`，打 0010 + 0011 补丁），`cargo build --target x86_64-apple-ios --release`（6m09s）→ 装进 `LilaSGal.app/Frameworks/siglus_rs.framework/siglus_rs`（26,115,720 B，含 `_shinki_emu_query` 导出、id `@rpath/siglus_rs.framework/siglus_rs`），ad-hoc 签名并 `codesign --verify --strict --deep` 通过；旧二进制备份在 VM `/Volumes/Build/tmp/arias_vm_sprb/old_siglus_rs_x86_64.bin`。
- **复测**（原版 `Gameexe.dat`，MD5 `6c81a6…`，AriaS 0.3.2 (33)，VM iPhone 17 iOS 26.5）：`open() OK raster=1920x1080` → 45s 背景、70s **到达标题画面**（Summer Pockets REFLECTION BLUE 标志 + START/CONTINUE/LOAD/CONFIG/QUIT，`fix_45_rot.png`、`fix_70_rot.png`）；`SimAuto` 在 (0.20, 0.32) 点 START 后进入开场正文文字「永遠みたいな夏を、駆け回っていた」「どんなに遊んでもやることは尽きなくて」（`fix_click_b_rot.png`、`fix_click_c_rot.png`）；全程无 `READBACK_TIMEOUT`/FAILED（`fix_70.log`、`fix_click.log`），进程内存约 396–407 MB。→ **SPRB 模拟器实测通过：标题 → 开场正文**（存读档/菜单/视频/分辨率未测）。
- 截图/日志（`D:\deepseekhs\YiyiYi\tmp\arias_vm_sprb\`）：`fix_45(_rot).png`、`fix_70(_rot).png`、`fix_70_menu_crop.png`、`fix_click_a/b/c(_rot).png`、`fix_70.log`、`fix_click.log`。

## 2026-12-19 0.3.3 基线四款新游戏模拟器探查与 0.3.4 (35) 补丁合入台账

- **2026-12-19 凌晨基线探查（AriaS 0.3.3 / VM iPhone 17 iOS 26.5，证据存 `D:\deepseekhs\YiyiYi\tmp\arias_vm_test_20261219\`，不入库）**：
  1. **《素晴日HD版》（BGI / `ethornell_rs`）**：模拟器实测通过「标题 → 正篇开场独白」（需目录保留原版 `BGI.exe` 供字节码 API 映射；`1280×960` 免责页 → 标题 `START/LOAD/CONFIG/EXIT` → 第一章开场独白，全程 0 崩溃，物理内存 208–233 MB；民间汉化封在 Windows 壳 `.exe` 内故显示日文；A3/A4/A5/A7 未测）。
  2. **《五彩斑斓的世界》（FVP / `rfvp`）**：`detector` 识别 `fvp`（`World.hcb`），`1024×640` 动态标题菜单通过（70 MB），点 `New Game` 进开场在 `0.3.3` 因 5s 同步 GPU 回读超时触发 `RFVP_NATIVE_WORKER_PANICKED`；已在 `0.3.4` 合入 `patches/fvp/0001-readback-and-panic-diagnostics.patch`（非致命 `try_map_to_rgba8` 降级 + 30s 上限 + 纹理缺失白图兜底 + panic 明文诊断）。
  3. **《想要传达给你的爱恋》（SoftPAL / `sena_rs`）**：`detector` 识别 `softpal`（100 分，`system.pac`），`.pac` 归档挂载正常，在 `0.3.3` 模拟器因 `wgpu` 默认 `max_inter_stage_shader_variables=16 > 15` 被拦；已在 `0.3.4` 合入 `patches/softpal/0001-wgpu-limits-adapter.patch`（钳制 `adapter.limits()`）。
  4. **《AIR》（2025 Steam 版，`AIR.exe` + `files/SCRIPT.PAK`）**：确认为 PROTOTYPE `LucaSystem` 移植引擎（非 RealLive），`detector` 返回 `unknown` 属预期。
- **AriaS 0.3.4 (35) 出包声明（未做重编后游戏实测）**：
  - `0.3.4 (35)` 已合入 Siglus 汉化变体与 Steam 官中 `language_code="zh"` 补丁（`patches/siglus/0012-chinese-variants-and-steam-zh.patch` + `0010` + `0011`）、SoftPAL `0001`、FVP `0001`、ONS/CMVS 垫片加固、2A 统一品牌加载页及 Carbon P0–P3 全栈修复，并完成双架构（`x86_64` 模拟器 + `arm64` 真机）编译与 IPA 静态验包；**按指令本版出包前跳过模拟器与真机游戏实测回归**，上述 `0.3.4` 新补丁的实际游玩表现均保持「待实测验证」状态。