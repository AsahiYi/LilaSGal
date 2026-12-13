# 引擎适配验收矩阵（8 项）

> 日期：2026-12-09 · 用途：把「能跑」和「完全适配」分开量化，避免用「支持 N 个引擎」这种模糊说法自我安慰。
> 判定规则：**8 项全过才算「完全适配」**；任一项未测 = 未适配，不许写「支持」。

---

## 1. 八项验收定义

| # | 项目 | 通过标准 | 怎么测 |
|---|---|---|---|
| A1 | 首次启动 | 从库点进 → 画面出现（非黑非卡）→ 可交互 | `LILAS_SIM_AUTO_GAME=<标题>` + 截图 |
| A2 | 二次进入 | 返回库 → 再进同一游戏，**不崩、不报错、可继续玩** | `LILAS_SIM_REOPEN_LOOP=2`，看 `open() OK` 是否两次都成功 |
| A3 | 存档 / 读档 | 存档后退出进程，重启读档，进度一致 | 游戏内手动 + 重启验证 |
| A4 | 系统菜单 / 右键 | 菜单可开、选项可用、能关闭回到游戏 | 游戏内手动 |
| A5 | 视频播放 | 开场 OP / 剧情视频能播（不黑屏、不崩） | 游戏内手动 |
| A6 | 字体与文本 | 中日文正常显示、无方框/乱码、字号随分辨率合理 | 游戏内手动 + 截图 |
| A7 | 分辨率与缩放 | 非 16:9 / 高 DPI 下不变形、不裁切 | 换设备或改窗口尺寸 |
| A8 | 崩溃恢复 | 强杀进程后重进，不残留坏状态（存档可读、无死锁） | `simctl terminate` 后重开 |

---

## 2. 当前状态（2026-12-13 更新）

> [Muse 2026-12-13] 项目已改名 AriaS by LilaS（显示层，Bundle ID/内部名保留，见 LilaSGalmemory.md §15.21）；下表分数不变。0.2.7 待 Yi 真机测，0.2.9（改名版）待 VM 恢复后编译出包。

| 引擎 | A1 | A2 | A3 | A4 | A5 | A6 | A7 | A8 | 合计 |
|---|---|---|---|---|---|---|---|---|---|
| **krkr2** | ✅ | ✅ | ✅真机 | ❓ | ❓ | ✅ | ❓ | ✅模拟器 | **5 / 8** |
| **LilaONS**（ONS） | ⚠️模拟器冒烟 | ⚠️模拟器重进 | ❓ | ❓ | ❓ | ⚠️模拟器 | ❓ | ❓ | **1.5 / 8** |
| **siglus_rs**（Siglus） | ✅ | ❓ | ❓ | ❓ | ❓ | ✅ | ❓ | ❓ | **2 / 8** |
| siglus_rs（RealLive） | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | **0 / 8** |
| siglus_rs（AVG32） | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | **0 / 8** |
| siglus_rs（UK2） | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | **0 / 8** |
| **ethornell_rs**（BGI） | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | **0 / 8** |
| **rfvp**（FVP） | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | **0 / 8** |
| **sena_rs**（SoftPAL） | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | **0 / 8** |

> krkr2 依据（2026-12-11）：A1/A2 模拟器 CafeStella LOOP5 6/6 + Yi 真机《天使纷扰》两种退出重进；A3/A6 Yi 真机确认存档/对话正常；A8 模拟器 kill -9 后重进。A4 系统菜单、A5 OP 视频、A7 分辨率/缩放未测。详见 LilaSGalmemory.md §15.10–§15.16 与 docs/OPEN-ISSUE-KRKR2-REENTRY.md §7。
> LilaONS 依据（2026-12-11）：模拟器合成 GBK 游戏 + 真游戏《妹调教日记》冒烟（标题画面、START、对话推进、同进程 stop+restart 重进）；真机横屏、存读档未测；0.2.6 起音频已接 shim 内环形缓冲 + AudioQueue（44100Hz s16 立体声），模拟器以接收/渲染帧数、非零采样占比、peak、queue_running 证明链路（不计入上表任何一格），Yi 真机测 0.2.6：有声但卡顿、日志界面不可见；0.2.7 已修（60Hz 节拍+预缓冲，模拟器 underrun 全程 0；日志浮层停留，截图可见），**真机听感与日志可见待 Yi 确认**；ONS 关键节点日志已进宿主 `last_launch.log`（`[INFO][ons] SHINKI_EMU_ONS_*`）。详见 LilaSGalmemory.md §15.15、§15.17、§15.18。

图例：✅ 通过 · ⚠️ 有条件通过（有兜底/有限制）· ❓ 未测 · ❌ 失败

> 打包、签名、`dlopen`、ABI 导出（六引擎 `dlopen=ok abi=true`，含 LilaONS，2026-12-11 0.2.6 自检实测）**不计入**这八项——那是「能加载」，不是「能用」。

## 2b. detector 识别证据（2026-12-11，不计入 A1–A8）

> [Muse 2026-12-11] 新增本节。依据：`cargo test -p lilas-core` 2026-12-11 实测
> **35 个单测 + 1 个集成测试全部通过**（见下表测试名，可复现）。
> 这些测试只证明“给定目录特征能识别出引擎”，**不证明 A1–A8**：
> 上表四行的 A1–A8 仍全部是 ❓ 未测，没有真游戏、没有模拟器/真机结果，
> 本节不改上表任何一格。下面“还缺什么”列出每个引擎补 A1–A8 需要的真游戏文件。

| 引擎 | detector 测试（`rust/lilas-core/src/detector.rs`） | 证明内容 | 还缺什么（补 A1–A8 用） |
|---|---|---|---|
| **siglus_rs**（Siglus） | `detects_siglus_scene_pck`（正例）、`detects_siglus_gameexe_scene`（既有正例）、`siglus_reallive_conflict_prefers_reallive`（既有反例：RealLive 目录不得判为 Siglus） | `Scene.pck` → siglus 70 分；`Gameexe.ini + Scene/*.x` → siglus 60 分；`render_mode` 为 `cpu_rgba8` | 1 款真 Siglus 游戏（带 `Scene.pck` 或 `Gameexe.ini + Scene/*.x` 的目录）；A1–A8 全未验证 |
| siglus_rs（RealLive / AVG32 / UK2） | `pdt_scores_with_gameexe_regardless_of_order`、`siglus_reallive_conflict_prefers_reallive`（既有） | `Gameexe.ini + Seen.txt` → reallive 90 分；`Gameexe.ini + .pdt` → reallive 70 分，与 `read_dir` 顺序无关 | 1 款真 RealLive/AVG32/UK2 游戏（带 `Gameexe.ini + Seen.txt + 若干 .pdt`）；A1–A8 全未验证 |
| **ethornell_rs**（BGI） | `detects_bgi_and_chinese_hint`（既有正例）、`detects_ethornell_packfile_magic`（新增正例 2）、`arc_without_bgi_magic_is_not_ethornell`（新增反例） | `BURIKO ARC20` / `PackFile` 魔数的 `.arc` → ethornell 90 分；无魔数的 `.arc` 不得误判；`render_mode` 为 `cpu_rgba8` | 1 款真 BGI 游戏（带 `.arc` 归档的目录）；A1–A8 全未验证 |
| **rfvp**（FVP） | `detects_fvp_hcb`（新增正例）、`detects_fvp_bch`（新增正例 2）、`hcb_txt_suffix_is_not_fvp`（新增反例） | `.hcb` / `.bch` → fvp 85 分；`movie.hcb.txt` 不得误判；`render_mode` 为 `cpu_rgba8` | 1 款真 FVP 游戏（带 `.hcb` / `.bch` 的目录）；A1–A8 全未验证 |
| **sena_rs**（SoftPAL） | `detects_softpal_pac_magic`（新增正例）、`detects_softpal_script_src`（新增正例 2）、`pac_without_magic_is_not_softpal`（新增反例） | `PAC ` 魔数的 `.pac` → softpal 85 分；`script.src` → softpal 40 分；无魔数的 `.pac` 不得误判；`render_mode` 为 `cpu_rgba8` | 1 款真 SoftPAL 游戏（带 `PAC ` 魔数 `.pac` 或 `script.src` 的目录）；A1–A8 全未验证 |

编码启发式（同批测试，不计入 A1–A8）：`japanese_kana_title_recommends_sjis`、
`japanese_kanji_only_title_recommends_sjis`（「千恋万花」纯汉字标题旧逻辑误判 gbk，现 sjis）、
`japanese_shared_kanji_title_recommends_sjis`（「学園」）、
`simplified_chars_title_recommends_gbk`（「星光咖啡馆与死神之蝶」含简体特有字「馆」）、
`traditional_chars_title_recommends_big5`（「星光咖啡館與死神之蝶」含繁体特有字「與」）、
`japanese_title_with_traditional_looking_kanji_recommends_sjis`（「龍が如く」不得误判 big5）。
旧的 `traditional_hint_recommends_big5` / `simplified_hint_still_recommends_gbk` 仍通过。

复现：`cargo test -p lilas-core`（`rust/` 目录下，Linux/host 可跑，无需真机）。

---

## 3. 每项的测试命令（可直接复制）

```bash
# 设备/模拟器通用：先确保游戏在 Documents/Games/<标题>/
SIMCTL_CHILD_LILAS_SIM_ENGINE_SELFTEST=1 \
  xcrun simctl launch --terminate-running-process booted com.lilasgal.app   # 加载层自检

SIMCTL_CHILD_LILAS_SIM_AUTO_GAME=<标题> SIMCTL_CHILD_LILAS_SIM_AUTO_MODAL=1 \
SIMCTL_CHILD_LILAS_SIM_RESCAN=1 \
  xcrun simctl launch --terminate-running-process booted com.lilasgal.app   # A1

SIMCTL_CHILD_LILAS_SIM_AUTO_GAME=<标题> SIMCTL_CHILD_LILAS_SIM_REOPEN_LOOP=2 \
  xcrun simctl launch --terminate-running-process booted com.lilasgal.app   # A2

xcrun simctl io booted screenshot /tmp/shot.png                              # A6/A7 取证
```

诊断文件（绕开 spdlog）：`Documents/dumped/probe.txt`、`Documents/dumped/setfail.txt`、`Documents/Logs/last_launch.log`。

---

## 4. 下一步排期建议

| 优先 | 动作 | 目标 |
|---|---|---|
| P0 | Yi 真机测 0.2.7：ONS 声音是否还卡/日志浮层/横屏/对话/存读档/重进 + krkr 弹窗闪现；VM 恢复后出 0.2.9 改名版并验证 #77 收窄 | ONS A1/A2/A3 真机确认 + 音频真机结论 |
| P1 | krkr2 A4/A5/A7 手测（系统菜单/OP 视频/分辨率） | 5/8 → 8/8 |
| P1 | RealLive / AVG32 / UK2 各准备一个真游戏 | 三项 0/8 → 2/8 起 |
| P1 | ethornell / rfvp / sena 各一个真游戏 | 同上 |
| P2 | A8 崩溃恢复统一测试脚本 | 全引擎共用 |

**验收纪律**：任何「支持某引擎」的说法必须附上本表对应行的实测截图或日志，否则一律写「已集成，未验证」。
