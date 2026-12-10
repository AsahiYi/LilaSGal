# krkr2 补丁清单（机械提取）

> 来源：`scripts/build_krkr2_ios.sh`（HEAD `6b2b862`，4,669 行，205,739 B），按文件里的 `# [DSH-PATCH-n]` 头部与 `ROLLED BACK` / `REMOVED` 标记自动生成。
> 日期 2026-12-11 · 生成者 DSH（苏苏）· **这是权威状态表，比任何文档叙述都准。**

状态说明：`ACTIVE` = 仍会打进引擎；`ROLLED BACK` = 曾尝试、已撤销；`REMOVED` = 已整段删除（含原因）。

| 补丁 | 状态 | 目标文件 | 作用 | 脚本行 |
|---|---|---|---|---|
| `#24` | ACTIVE | `shinki/native/NativeSession.cpp` | TVPAddLog 在 iOS 嵌入式构建里是空宏（字符串不会进二进制）， | 3177 |
| `#26` | ACTIVE | `shinki/native/NativeSession.cpp` | NativeSession::shutdown(): 销毁 VM 前强制两轮 GC | 3183 |
| `#27` | ACTIVE | `shinki/native/NativeSession.cpp` | shutdown 失败时打印 eTJS 脚本栈，定位 "Cannot convert (() to Object)" 来源 | 3211 |
| `#28` | ACTIVE | `cpp/core/tjs2/tjsError.cpp` | log member name on TJS_E_ACCESSDENYED (read-only property write) | 3230 |
| `#29` | ACTIVE | `shinki/native/NativeSession.cpp` | diagnostic: allow skipping TVPSystemUninit between sessions | 3257 |
| `#30` | ACTIVE | `shinki/native/NativeSession.cpp` | experiment: VM-only teardown switch | 3283 |
| `#31` | ACTIVE | `cpp/core/base/SysInitIntf.cpp` | clear the at-exit registry at session start (no duplicate handlers) | 3310 |
| `#32` | ACTIVE | `cpp/core/sound/win32/WaveImpl.cpp` | allow audio re-init per session | 3337 |
| `#33` | ACTIVE | `—` | offline-safe: only fetch when the pinned commit is missing | 77 |
| `#34` | ACTIVE | `—` | offline-safe: submodules are usually already checked out; a network | 82 |
| `#35` | ACTIVE | `cpp/core/environ/Application.cpp` | instrumentation inside tTVPApplication::Run() | 3365 |
| `#36` | ACTIVE | `cpp/core/visual/WindowIntf.cpp` | reset window-layer statics per session | 3392 |
| `#37` | ROLLED BACK | `vcpkg/ports/cocos2dx` | ROLLED BACK 2026-12-09: swallowing the access-denied made the KAG | 4460 |
| `#38` | ACTIVE | `cpp/core/base/ScriptMgnIntf.cpp` | log System native-class pointer per session | 3426 |
| `#38b` | ACTIVE | `cpp/core/base/ScriptMgnIntf.cpp` | persistent pointer trace via stdio (app container file) | 3445 |
| `#39` | ROLLED BACK | `vcpkg/ports/cocos2dx` | ROLLED BACK 2026-12-09: the storage-dump hook did not compile against | 4453 |
| `#41` | ROLLED BACK | `shinki/native/NativeSession.cpp` | ROLLED BACK 2026-12-09 | 3476 |
| `#42` | ACTIVE | `shinki/native/NativeSession.cpp` | dump game storages (proven insertion technique) | 3477 |
| `#43` | ACTIVE | `shinki/native/NativeSession.cpp` | probe script-global identity + debugWindowEnabled presence | 3549 |
| `#45` | ACTIVE | `cpp/core/environ/Application.cpp` | file-based probe (log pipeline unreliable, see D45) | 3595 |
| `#46` | ACTIVE | `cpp/core/tjs2/tjsInterCodeExec.cpp` | property-write failure probe: real objthis + object fingerprint | 3671 |
| `#47` | ACTIVE | `shinki/native/NativeSession.cpp` | dbgwin probe (READ-ONLY, env-gated): one line per new global | 3736 |
| `#48` | ROLLED BACK | `—` | ROLLED BACK 2026-12-09: retrying the write after DeleteMember made the | 4432 |
| `#49` | ROLLED BACK | `cpp/core/base/ScriptMgnIntf.cpp` | ROLLED BACK 2026-12-09: overwriting the stale closure via TJS_IGNOREPROP | 3800 |
| `#50` | ACTIVE | `cpp/core/base/ScriptMgnIntf.cpp` | count storage script executions (file probe) | 3806 |
| `#51` | ACTIVE | `cpp/core/base/ScriptMgnIntf.cpp` | trace every TVPExecuteStorage call + its resolved path | 3855 |
| `#52` | ACTIVE | `cpp/core/base/ScriptMgnIntf.cpp` | inline dump of the swallowed startup.tjs error (minimal surface) | 3907 |
| `#53` | ACTIVE | `cpp/core/tjs2/tjsInterCodeExec.cpp` | log property reads through a NULL object (insert AFTER decls) | 4093 |
| `#54` | ACTIVE | `cpp/core/tjs2/tjsInterCodeExec.cpp` | ring-buffer call trace for KAGWindow* entries | 4141 |
| `#55` | ACTIVE | `cpp/core/tjs2/tjsInterCodeExec.cpp` | FIX: null objthis falls back to the global object (top-level `this`) | 4397 |
| `#56` | ACTIVE | `cpp/core/tjs2/tjsInterCodeExec.cpp` | correlate class instantiation vs null objthis entries (+ caller hint) | 4198 |
| `#57` | ACTIVE | `cpp/core/tjs2/tjsInterCodeExec.cpp` | FIX: objthis-proxy must not be a stack local | 4264 |
| `#58` | ACTIVE | `cpp/core/tjs2/tjsInterCodeExec.cpp` | null `%-2` (objthis-proxy) falls back to the global object on read (v2) | 4308 |
| `#59` | ACTIVE | `cpp/core/tjs2/tjsInterCodeExec.cpp` | log the exact IP of a null-object property read | 4342 |
| `#60` | REMOVED | `—` | REMOVED 2026-12-10: brace/py-quoting damage; timing tested host-side instead. | 4665 |
| `#61` | REMOVED | `—` | REMOVED 2026-12-10: per-read file probes were far too noisy for a | 4666 |
| `#62` | REMOVED | `—` | REMOVED 2026-12-10: null-yield changed the error but did not fix it, and | 4668 |
| `#65` | ACTIVE | `cpp/core/tjs2/tjsInterCodeExec.cpp` | MenuItem read trace: ip + register type/object | 3950 |
| `#66` | ACTIVE | `cpp/core/tjs2/tjsInterCodeExec.cpp` | log calls on a null object (unique anchor) | 3971 |
| `#67` | ACTIVE | `cpp/core/tjs2/tjsVariant.cpp` | trace who throws the null-access error (offset inside the image) | 3994 |
| `#68` | ACTIVE | `cpp/core/tjs2/tjsInterCodeExec.cpp` | log failing property reads (hr/member/obj/objthis/ip) | 4021 |
| `#69` | ACTIVE | `cpp/core/tjs2/tjsInterCodeExec.cpp` | null frame slot + global-name read -> resolve against global | 4045 |
| `#70` | ACTIVE | `cpp/core/base/ScriptMgnIntf.cpp` | seed an empty ShortCutInitialPadKeyMap (gamepad shim) | 4068 |

---

## 关键问答（可直接引用）

- **ACTIVE**（仍在引擎里）：`#24`, `#26`, `#27`, `#28`, `#29`, `#30`, `#31`, `#32`, `#33`, `#34`, `#35`, `#36`, `#38`, `#38b`, `#42`, `#43`, `#45`, `#46`, `#47`, `#50`, `#51`, `#52`, `#53`, `#54`, `#55`, `#56`, `#57`, `#58`, `#59`, `#65`, `#66`, `#67`, `#68`, `#69`, `#70`
- **ROLLED BACK**：`#37`, `#39`, `#41`, `#48`, `#49`
- **REMOVED**：`#60`, `#61`, `#62`

逐项确认：

| 问题 | 结论 |
|---|---|
| `#55` — objthis 为 null 时回退 global（入口处） | **ACTIVE** |
| `#58` — `%-2` 为 Null 时回退 global（读取点，v2） | **ACTIVE** |
| `#69` — 空帧槽（负号寄存器）+ tvtNull → 回退 global | **ACTIVE** |
| `#70` — startup 前把 `ShortCutInitialPadKeyMap` 塞成空 Dictionary | **ACTIVE** |
| `#62` — null 读 → 产出 void | **REMOVED** |
| `#64` — startup.tjs 一次性重试 | **（脚本里找不到）** |
| `#57` — objthis-proxy 由栈局部改堆分配 | **ACTIVE** |
| `#47` — 每会话 global 指纹（已改只读 + 门控） | **ACTIVE** |

---

## ⚠️ 重要更正：脚本 = HEAD 的实际状态，不等于「已发布 0.2.2 二进制」

**先更正一条此前的错误叙述**：之前几篇 changelog（D57–D59 一带）写过「`#55` 已回滚」，**这不准确**。
按脚本实际内容核对，**语义型补丁在 HEAD 里的真实存在情况**如下（用各自代码里的标记串计数）：

| 补丁 | 语义 | 标记串 | 在脚本里出现次数 | 结论 |
|---|---|---|---|---|
| `#55` | 入口处 objthis 为空 → 回退 global | `DSH-OBJTHIS-FIX` | **1** | **仍在（ACTIVE）** |
| `#57` | objthis-proxy 由栈局部改堆分配 | `DSH-PROXY-HEAP` | 4 | 仍在 |
| `#58` | 读取点 `%-2` 为 Null → 回退 global | `DSH-PROXY-FALLBACK` | 4 | **仍在（ACTIVE）** |
| `#69` | 空帧槽 + `tvtNull` → 回退 global | `DSH-GLOBAL-FALLBACK` | 4 | 仍在（实验） |
| `#70` | startup 前塞空 `ShortCutInitialPadKeyMap` | `dshEnsurePadKeyMapShim` | 4 | 仍在（实验） |
| `#62` | null 读 → void | `DSH-NULL-YIELD` | **0** | 已彻底删除 ✔ |
| `#64` | startup 一次性重试 | `dshRetryCount` | **0** | 已彻底删除 ✔ |

**所以：今天从 HEAD `6b2b862` 重新构建，产物会和已发布的 0.2.2 *不一样***（会带上 `#55/#57/#58/#69/#70`）。

## 已发布 0.2.2 二进制里到底有什么（对 IPA 直接验字面量，可复核）

方法：解开 `LilaSGal-unsigned.ipa` → 取 `Payload/LilaSGal.app/Frameworks/krkr2.framework/krkr2`（46,840,800 B）→ 在 ASCII 里数各探针的**格式串字面量**（格式串会被编进二进制，注释不会）。

| 字面量 | 计数 | 判定 |
|---|---|---|
| `global-fallback member=` | **0** | `#69` **不在**已发布包里 ✔ |
| `seeded ShortCutInitialPadKeyMap` | **0** | `#70` **不在**已发布包里 ✔ |
| `yield-void member=` | **0** | `#62` 不在 ✔ |
| `read MenuItem obj=` | **0** | `#65` 不在 ✔ |
| `throw#` | **0** | `#67` 不在 ✔ |
| `null-object read member=` | **1** | `#53` **在**包里（低频，仅命中时写一行） |
| `ENTRY-NULL this=` | **1** | `#56` **在**包里（每次 class 进入写一行 → 就是 `newtrace.txt` 那 4,178 行） |

`#55`/`#57`/`#58` 没有可检索字面量，**无法用这种方法判定**；但按时间线（0.2.2 构建于 12-10 02:56 / 10:5x，`#69`/`#70` 于 15:4x / 19:0x 才加入），它们**很可能在 0.2.2 里**。

### 因此交接时必须说清的两件事

1. **要复现同一现象**，请用**已发布的 0.2.2**（sha `91528bc2…`），或用 HEAD 构建后明确记录「这次带 `#69/#70`」。两者失败点不同：0.2.2 停在 `ShortCutInitialPadKeyMap`，带 `#69/#70` 的停在 `.count`。
2. **要验证「严格语义」**，必须先删掉 `#55`/`#58` 的代码块（它们是语义改动），再构建；否则谈不上严格。
