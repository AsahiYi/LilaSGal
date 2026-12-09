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

## 2. 当前状态（2026-12-09）

| 引擎 | A1 | A2 | A3 | A4 | A5 | A6 | A7 | A8 | 合计 |
|---|---|---|---|---|---|---|---|---|---|
| **krkr2** | ✅ | ⚠️保活兜底 | ❓ | ❓ | ❓ | ⚠️ | ❓ | ❓ | **1.5 / 8** |
| **siglus_rs**（Siglus） | ✅ | ❓ | ❓ | ❓ | ❓ | ✅ | ❓ | ❓ | **2 / 8** |
| siglus_rs（RealLive） | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | **0 / 8** |
| siglus_rs（AVG32） | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | **0 / 8** |
| siglus_rs（UK2） | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | **0 / 8** |
| **ethornell_rs**（BGI） | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | **0 / 8** |
| **rfvp**（FVP） | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | **0 / 8** |
| **sena_rs**（SoftPAL） | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | ❓ | **0 / 8** |

图例：✅ 通过 · ⚠️ 有条件通过（有兜底/有限制）· ❓ 未测 · ❌ 失败

> 打包、签名、`dlopen`、ABI 导出（五引擎 `dlopen=ok abi=true`）**不计入**这八项——那是「能加载」，不是「能用」。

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
| P0 | krkr2 A2 根因（`obj=0x60000348ae40` 取类名） | A2 → ✅，撤掉保活依赖 |
| P0 | krkr2 A3/A4/A5/A6 手测 | 把 1.5/8 抬到 6/8 以上 |
| P1 | RealLive / AVG32 / UK2 各准备一个真游戏 | 三项 0/8 → 2/8 起 |
| P1 | ethornell / rfvp / sena 各一个真游戏 | 同上 |
| P2 | A8 崩溃恢复统一测试脚本 | 全引擎共用 |

**验收纪律**：任何「支持某引擎」的说法必须附上本表对应行的实测截图或日志，否则一律写「已集成，未验证」。
