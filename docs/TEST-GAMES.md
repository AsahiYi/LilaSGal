# 游戏回归库台账（TEST-GAMES）

> [Muse 2026-12-11] 新建。依据：docs/QK-ROADMAP.md §5「游戏回归库：每个引擎 1–3 款，记录在 docs/TEST-GAMES.md（只记名字和版本，游戏本身不进仓库）」。
> 纪律：只记游戏名、引擎、版本/来源渠道，**不记盗版来源，不放游戏文件**。
> 没有真机/模拟器实测证据的项一律写「未验证」，不编任何已测试的游戏。
> detector 识别测试（见 docs/ENGINE-ACCEPTANCE.md §2b）只证明“给定目录特征能识别出引擎”，**不证明 A1–A8**。

## 已有真游戏（1 款）

| 游戏 | 引擎 | 版本 / 来源渠道 | 状态 | 证据 |
|---|---|---|---|---|
| CafeStella（星光咖啡馆与死神之蝶） | krkr2 | KR 官中 | A1–A8 全未验证 | krkr2 二次进入证据包：`docs/evidence/2026-12-11-reentry/`（分支 `evidence/krkr2-reentry-20261211`，commit `08d3b0a`；含 transcripts、RAW xp3-list、patch-inventory，**无 dumped/ 原始日志**——VM 当时关机，见证据包说明） |

## 还缺的真游戏（待填项，全部未验证）

> 依据：docs/ENGINE-ACCEPTANCE.md §2b「还缺什么」列。每一行都是一项待办：拿到游戏后按 A1–A8 逐项填表，证据进对应引擎的验收行。

| 引擎 | 需要的真游戏（目录特征） | 状态 |
|---|---|---|
| Siglus（siglus_rs） | 1 款真 Siglus 游戏（带 `Scene.pck` 或 `Gameexe.ini + Scene/*.x` 的目录） | 未验证：无游戏，A1–A8 全未验证 |
| RealLive / AVG32 / UK2（siglus_rs） | 1 款真 RealLive/AVG32/UK2 游戏（带 `Gameexe.ini + Seen.txt + 若干 .pdt`） | 未验证：无游戏，A1–A8 全未验证 |
| BGI（ethornell_rs） | 1 款真 BGI 游戏（带 `.arc` 归档的目录） | 未验证：无游戏，A1–A8 全未验证 |
| FVP（rfvp） | 1 款真 FVP 游戏（带 `.hcb` / `.bch` 的目录） | 未验证：无游戏，A1–A8 全未验证 |
| SoftPAL（sena_rs） | 1 款真 SoftPAL 游戏（带 `PAC ` 魔数 `.pac` 或 `script.src` 的目录） | 未验证：无游戏，A1–A8 全未验证 |
| krkr2（补充回归） | M3 要求 2–3 款不同年代的 krkr 游戏做回归（KAG3 老游戏、krkrz 新游戏；CafeStella 已有，见上表） | 未验证：KAG3 老游戏、krkrz 新游戏均无，A3–A8 全未验证 |
| TyranoScript（WKWebView） | 1 款真 TyranoScript 游戏（容器已有，未测） | 未验证：无游戏，A1–A8 全未验证 |

## 填表规则

1. 新游戏入库只加一行：游戏名、引擎、版本/来源渠道、状态（默认全未验证）。
2. 每项 A1–A8 通过必须附截图或日志证据（路径或 commit），否则保持「未验证」。
3. 游戏文件本身永远不进仓库；来源渠道只写合法持有渠道，不写下载链接。
