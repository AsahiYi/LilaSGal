# krkr2「返回库后再进」未决问题 · 交接说明（OPEN-ISSUE）

> 2026-12-10 · 作者：DSH（苏苏）· 状态：**已解决（2026-12-11，见 §7）**
> [Muse 2026-12-11] 数字更正：头部写的“8 类”与正文 §3 列出的 13 条已排除假设不一致，应为 13 条（见 LilaSGalmemory.md §10.3）。原文保留，仅加此标注。
> 读法：先看 §7 解决结论；§1–§6 为历史记录，其中 §2 第 3 条（`%20`/`tvtNull`）与 §3 假设 1（framework 卸不掉无关）已被后续实测推翻，见 §7 更正。

---

## 1. 现象

| 场景 | 结果 |
|---|---|
| 首次进入游戏（`open()` 第一次） | ✅ 正常，`open() OK raster=1920x1080` |
| 返回库 → 再进（宿主走保活 resume） | ✅ 正常（不重新初始化，属绕过） |
| 强制 `stop()` → `start()`（`LILAS_SIM_REOPEN_LOOP`） | ❌ `open() FAILED status=7`，App 弹 `KRKR_NATIVE_EXCEPTION` |

错误原文（严格语义下）：

```
Accessing to nullptr object
@line(1) initialize.tjs
trace: override.tjs[KAGWindow_createMyMenus]
   <-- override.tjs[KAGWindow_createMenus]
   <-- mainwindow.tjs[KAGWindow]
   <-- initiallze.tjs
   <-- startup.tjs
```

---

## 2. 证据链（按时间顺序，全部实测）

1. `startup.tjs` 在会话 2 抛异常，被引擎**吞掉**（只进 spdlog），随后走兜底 `system/Initialize.tjs`（1,300 B）；兜底脚本写 `debugWindowEnabled` 时才暴露出「只读属性」错误 —— **`debugWindowEnabled` 是次生现象**。
2. 归档里同时存在 `system/Initiallze.tjs`（26 KB，游戏真初始化）与 `system/Initialize.tjs`（1,300 B，引擎兜底），会话 1 走前者、会话 2 因 startup 失败而走后者。
3. 崩溃点精确到寄存器：`VM_GPD` 读 `%20.MenuItem`，其中 `%20` 是**本地寄存器且值为 `tvtNull`**（`#53`/`#59` 实测：`code2=20 tgt_ty=1`）。
4. `global.MenuItem` 在**会话 1 也是 null**（`#61` 实测 `rc=0 ty=1`）→ 与「类/全局是否注册」无关。
5. 会话 2 的脚本执行序列与归档解析路径与会话 1 **完全一致**（`Menus.tjs` 来自 `data.xp3`、`MainWindow.tjs` 来自 `patch.xp3`、`Override.tjs` 来自 `data.xp3`）。
6. 「class 上下文以 null objthis 进入」是**常态**（单会话 700+ 次），不是异常特征。

---

## 3. 已排除的假设（别再重走）

| # | 假设 | 实验 | 结果 |
|---|---|---|---|
| 1 | framework 卸不掉导致状态残留 | `dlclose` 对比 / `LILAS_NO_EVICT` | ❌ 无关 |
| 2 | 跳过 uninit 就能过 | `LILAS_SKIP_UNINIT` / `LILAS_UNINIT_VM_ONLY` | ❌ 无关 |
| 3 | 脚本 global 是只读的 | 四路 `PropSet` + `PropGet` | ❌ 可写 |
| 4 | `System` 对象只读 | 同上 | ❌ 可写 |
| 5 | 失败时「删成员 + 重试」 | `#48` | ❌ 触发 305 次自递归 |
| 6 | 失败时用 `TJS_IGNOREPROP` 覆盖 | `#49` | ❌ 同上 |
| 7 | objthis 为 null 时回退 global | `#55`（入口）、`#58`（读取点） | ❌ 无效（判定寄存器也选错过一次） |
| 8 | 宿主停机/启动太快（竞态） | `stop→start` 间隔 2.5s → **8s** | ❌ 照样崩 |
| 9 | 探针太"重"才不崩 | 加大落盘（`#59` 16 万行） | ⚠️ 会掩盖崩溃，属**时序干扰**，不是修复 |
| 10 | 引擎 `new` 丢 objthis | `#56` 记录 `NEW class=KAGWindow dsp=非空` | ❌ `new` 正常 |
| 11 | `MenuItem` 未注册 | `#61` 单行探针 | ❌ 两会话都存在但为 null |
| 12 | 容忍 null 读即可 | `#62`（null 读→void） | ❌ 只是把错误推到 `Cannot convert (() to Object)` |
| 13 | startup 一次性重试 | `#64` | ❌ 重跑整套初始化（18 个插件重载）仍失败 |

**教训（工程侧）**：`#60`、`#62` 的回滚都出现过「没删干净」——回滚后必须 `grep -c <标记>` 归零才算完成（D70 就是因此重出了包）。

---

## 4. 下一步那一枪（决定性，成本 ~15 分钟）

**目标**：证明「同一个指令，会话 1 的 `%20` 是对象、会话 2 是 null」，然后找出**谁把对象赋给了它**。

做法：

1. 在 `VM_GPD` 里，当 `ip` 等于崩溃那一条（先用 `#59` 记录到具体 ip，如 22 / 77 / 175 之一）、且成员名为 `MenuItem` 时，**记录 `ra[code[2]]` 的类型与对象指针**（两会话各一次即可）；
2. 若会话 1 是对象、会话 2 是 null → 用同一个 `ip` 反查 `tjs2dec disasm` 的 `Override.tjs` 对应行，找到给 `%20` 赋值的那条指令（多半是一条 `calld`：某个函数在会话 2 返回了 null）；
3. 再把那个函数的**入参**打出来，看会话 2 传入的值是否为空 → 一路回溯到第一个「本该有值却为空」的点。

**另一种更快的路（需要外部输入）**：拿 `initiallze.tjs`/`override.tjs` 的**源码级文本**（非字节码）与一份**参考 KiriKiri2 实现**对照这段菜单构建逻辑，看它对 null 的容忍度。本项目目前只有字节码 + `tjs2dec` 反汇编，缺这一层对照。

---

## 5. 当前交付状态

| 项 | 值 |
|---|---|
| IPA | 88,078,022 B，sha256 `91528bc26d4a44149e96f4668c0beb6e9c216d8241451a8b9b9ac07e8b4807a0` |
| 用户可见路径 | 首次进入 ✅、返回库再进 ✅（保活 resume）、`REOPEN_LOOP` ❌ |
| 引擎契约 | `engines/manifest.json` 中 krkr `reentrant:false`（同进程重入暂不支持，宿主走保活） |
| 保留补丁 | `#52`（startup 异常落盘，低噪声）、`#57`（objthis-proxy 堆化，隐患修复） |

---

## 6. 2026-12-10 19:4x 最终更新（第 15 轮）

**失败点已两次前移**：`MenuItem` → `ShortCutInitialPadKeyMap` → **`count`**。

- `#69`（空帧槽读全局→回退 global）实测触发 **94 次**，把 `ShortCutInitialPadKeyMap` 那一关过了；
- `#70`（startup 前把 `ShortCutInitialPadKeyMap` 塞成空 `Dictionary`）确认执行（`dumped/padmap_shim.txt`），失败点随之前移到 `.count`；
- 结论：该游戏 `startup.tjs` 依赖 `gamepad.dll` 等**未实现插件**提供的全局，每补一个桩就能往前推一格，但这是逐点打补丁，且 `#69/#70` 改变语义，**不进正式包**。

**根治路线（性价比排序）**

1. 补 `gamepad.dll` / `kztouch.dll` / `wfBasicEffect.dll` / `proxyfs.dll` 的最小实现；
2. 引擎侧做「startup 期缺失全局 → 自动供给空对象」的白名单机制（比逐点补丁可控，但要逐项列名）；
3. 或固定 `reentrant:false`，宿主永久走保活（当前策略，用户可见路径零报错）。

**正式交付**：0.2.2 (13)，88,078,022 B，sha256 `91528bc26d4a44149e96f4668c0beb6e9c216d8241451a8b9b9ac07e8b4807a0`。

---

## 7. 解决结论（2026-12-11，Muse）

三层根因叠加，逐层修复（补丁都在 `scripts/build_krkr2_ios.sh`，删块即回滚）：

1. **冷启动 `.count ip=741`**：元凶是 #69 本身——回退 global 的条件太宽，把装 25 个归档名的真 Array 换成没有 `count` 的 global。#72 收窄为「槽位真的没有对象（`clo.Object == nullptr`）才回退」。证据：#71 探针 `code2=-80 ty=1`（code2 是字节偏移，-80 = %-4；ty=1 是 tvtObject 不是 null——§2 第 3 条的 `%20`/`tvtNull` 解读错误），反汇编定位 `system/Initiallze.tjs` 顶层循环。
2. **多局后事件空指针自退**：dlclose 从不真卸载 framework（含 ObjC 类，§3 假设 1 的「无关」结论错误），而 #31 每局清空 at-exit 注册表——约 30 个 handler 全是 load 时静态构造、不会重新注册，从第 2 局起 teardown 不跑，孤儿逐局累积（#74 诊断：atexit=0、timers 31→62→93→124）。#75 撤销 #31 的 clear()，teardown 恢复；修复后 timers 恒 31、atexit=23、STOP evq=0。
3. **真机重进 SIGSEGV**（《天使纷扰》，模拟器 CafeStella 不复现）：死会话孤儿的脚本 finalize 抛错时，`TJSGetExceptionObject` 无空检查解引用已释放的 Global，崩在构造异常对象里，#73 的 catch 来不及。#76 双保险：死会话 finalizer 直接跳过 + `TJSGetExceptionObject` 空守卫；#73 catch 保留。finalize 异常转储 80→0。

验证证据：模拟器 CafeStella LOOP5（6 会话）6/6、UnhandledExc/FINISHED 0；Yi 真机 0.2.4 (15)《天使纷扰》两种退出后重进不再闪退，存档/对话正常。宿主干净退出直接回游戏库、弹窗闪现已修（0.2.5）；manifest krkr `reentrant=true`。

残留（非致命）：`ShortCutInitialPadKeyMap ip=2` readfail 仍在；#58 有与 #69 修复前同款过宽条件，已由 #77 收窄（2026-12-13，构建脚本 patch 块，待 VM 重编验证）；#69/#70 好处未证实，待 A/B。
