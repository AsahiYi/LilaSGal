# krkr2 二次进入 · 证据包（2026-12-11）

> 日期：2026-12-11 · 游戏：星光咖啡馆与死神之蝶（CafeStella，KR 官中）· 目标：**模拟器 x86_64**（真机 arm64 未跑这一轮）· 复现方式：`LILAS_SIM_REOPEN_LOOP=1`（1 次强制 退→再进，共 2 个会话）· IPA：0.2.2 (13) sha256 `91528bc2…5e8a69ea`（本轮日志来自更早的几次运行，见下方「来源与可信度」）
>
> **本目录只放证据，不含游戏本体、不含整份游戏脚本、不含 IPA、不含任何凭据。**

---

## 0. 一句话结论（缺口在哪）

VM（构建机 / 模拟器宿主）**当前关着**，沙盒里的 `Documents/dumped/*` 原始文件**这次取不出来**。
所以本目录分两类内容，**已逐文件标注**：

| 类别 | 标记 | 说明 |
|---|---|---|
| 直接从源头生成的原始数据 | `RAW` | 本轮在 Windows 侧用 `tools/xp3dump4.py` 对本地游戏归档现场生成（`xp3-list.txt`、`script-inventory.txt`） |
| 从既有记录复述的证据 | `TRANSCRIPT` | 苏苏在会话里读过并记录下来的日志内容，逐字复述，**不是文件拷贝**；原始文件仍在 VM 沙盒，等 VM 起来可重新采集覆盖 |
| 无法提供 | `MISSING` | 明确写清缺什么、为什么缺、怎么补 |

---

## 1. 文件清单

| 路径 | 类别 | 内容 |
|---|---|---|
| `game-info.txt` | RAW | 游戏标题 / 目标架构 / IPA 版本与 sha256 / 复现步骤 / 采集约定 |
| `xp3-list.txt` | RAW | `data.xp3`（46,976 条）+ `patch.xp3`（1,155 条）的**条目名 + 解压后大小**，共 48,131 条；**不含任何文件内容** |
| `script-inventory.txt` | RAW | 目标脚本落在哪个归档、精确名字、大小 |
| `logs/README.md` | — | `TRANSCRIPT` 的阅读约定与缺口说明 |
| `logs/transcript-20261210-reentry.md` | TRANSCRIPT | `last_launch.log` / `startup_error.txt` / `readfail.txt` / `nullread.txt` / `nullthrow.txt` / `padmap_shim.txt` / `globalfb.txt` / `menuread.txt` / `gpdnil.txt` / `newtrace.txt` / `exec2.txt` / `dbgwin.txt` / `setfail.txt` / `callring.txt` / `exec.txt` 的逐文件复述 |
| `tjs/disasm-previously-captured.md` | TRANSCRIPT | 之前用 `tjs2dec` 拿到的关键反汇编片段（含 ip 与调用链），原样保留 |
| `tjs/README.md` | — | 为什么这次不能给完整反汇编（脚本是 `TJS2100` 字节码，`tjs2dec` 只在 VM 上） |
| `patch-inventory.md` | RAW | **从 `scripts/build_krkr2_ios.sh`（HEAD `6b2b862`）机械提取**的全部 DSH-PATCH 编号 + 目标文件 + 状态（ACTIVE / ROLLED BACK / REMOVED）。可直接回答「`#69`/`#70`/`#55`/`#58` 现在到底在不在」 |

---

## 2. 缺口（MISSING）与补法

| 缺口 | 原因 | 补法 |
|---|---|---|
| `Logs/last_launch.log` 原始文件 | VM 关闭，沙盒取不出 | 起 VM 后：`C=$(xcrun simctl get_app_container booted com.lilasgal.app data); cp "$C/Documents/Logs/last_launch.log" .` |
| `dumped/*` 十四个原始文件 | 同上 | 同上，整目录拷出（清单见 `logs/README.md`） |
| Override.tjs / MainWindow.tjs / Initiallze.tjs 的**函数级反汇编** | 脚本是字节码 `TJS2100`，反汇编工具 `tjs2dec` 只在 VM 上，本机没有 Rust 工具链 | ① 起 VM 用 `tjs2dec disasm` 现场出片段；② 或授权在本机装 rustup 后从 `xmoezzz/tjs2Decompiler` 自建（需联网）；③ 或先把 6 个字节码文件私下传给你 |
| `/research/` 目录清单 | 仓库里被 `.gitignore` 排除，本机不存在（只在 VM） | 起 VM：`find <research> -type f -printf '%s\t%p\n' | sort -k2 > research-tree.txt` |
| 会话 1 vs 会话 2 的 `ra[code[2]]` 对照 | 需要一次带 `LILAS_PROBE_GPD=1` 的运行，VM 关着做不了 | 已在 `tjs/disasm-previously-captured.md` 里给出**已有的部分**（`menuread.txt` 696 行两会话同分布，全部 `ty=1`） |
| 构建日志（cargo.jsonl / core-ci report） | 在 VM `out/engines/`，未拷回 | 起 VM 后从 `out/engines/` 取摘要 |

---

## 3. 已经能确定的事（不依赖 VM）

1. **`#69` 与 `#70` 都在脚本里、是 ACTIVE 状态**（见 `patch-inventory.md`）；`#55`/`#58`/`#62`/`#64`/`#60`/`#61`/`#63` 为 ROLLED BACK / REMOVED。
2. **脚本版本与 GitHub HEAD 一致**：Windows 工作区 `git status` 为空，`HEAD == origin/main == 6b2b862`（`build_krkr2_ios.sh` 205,739 B，4,669 行）。
3. **6 个目标脚本的大小/归属**（与早前记录完全吻合）：
   ```
   mainwindow.tjs          patch.xp3    431,024 B
   sysscn/override.tjs     data.xp3     130,544 B
   system/menus.tjs        data.xp3      33,752 B
   system/initiallze.tjs   data.xp3      26,592 B   ← 游戏真初始化（两个 l）
   startup.tjs             data.xp3       2,684 B
   system/initialize.tjs   data.xp3       1,300 B   ← 引擎兜底
   ```
4. 归档里 `system/Initialize.tjs`（1,300 B）与 `system/Initiallze.tjs`（26,592 B）**同时存在**，且前者只是兜底——这一点由 `xp3-list.txt` 可直接核。

---

## 4. 复现步骤（采集约定）

```
# 干净跑一次，不混多次结果
xcrun simctl install booted <LilaSGal.app 0.2.2>
C=$(xcrun simctl get_app_container booted com.lilasgal.app data)
rm -rf "$C/Documents/dumped" "$C/Documents/Logs/last_launch.log"

SIMCTL_CHILD_LILAS_SIM_AUTO_GAME=星光 \
SIMCTL_CHILD_LILAS_SIM_AUTO_MODAL=1 \
SIMCTL_CHILD_LILAS_SIM_REOPEN_LOOP=1 \
  xcrun simctl launch --terminate-running-process booted com.lilasgal.app
# 等 30~40 秒后开始收集
```

每个文件头建议统一加一行：

```
# date=2026-12-11 game=CafeStella target=sim-x86_64 ipa=0.2.2/91528bc2 reopen=1 session=2
```
