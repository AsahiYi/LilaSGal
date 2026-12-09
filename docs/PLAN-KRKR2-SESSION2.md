# krkr2 二次进入 · 根因攻坚方案（PLAN-v2）

> 2026-12-09 · 作者：DSH（苏苏）· 依据：Claude 的 `QK-REVIEW.md` / `QK-ROADMAP.md` + 我本轮在 VM 源码上的复核
> 本方案**只保留可验证的事实**，并把「谁说的」标清楚：✅=我已在源码/日志上复核，📄=仅文档记载，❓=未知。

---

## 0. 一句话结论（已复核）

**`debugWindowEnabled` 只读不是根因，它是「兜底路径」撞上的结果。**

会话 2 的真实链条（✅ 源码 `cpp/core/base/ScriptMgnIntf.cpp:1015-1050`）：

```
TVPStartupSuccess = false;
try { TVPExecuteStorage("startup.tjs"); TVPStartupSuccess = true; }
catch(eTJSScriptError) {
    spdlog::warn("startup.tjs threw scriptErr=… trace=…");   ← 只进 spdlog，App 日志里没有
    if (!TVPIsExistentStorage("system/Initialize.tjs")) throw;   ← 存在就吞掉
}
if (!TVPStartupSuccess) {
    TVPExecuteStorage("system/Initialize.tjs");   ← 兜底，就是它写了 debugWindowEnabled 并失败
    TVPStartupSuccess = true;
}
```

所以：**会话 2 的 `startup.tjs` 抛了异常 → 被吞 → 走兜底 `system/Initialize.tjs`（1300 B）→ 这个脚本写 `debugWindowEnabled` → 撞上只读。**

会话 1 不失败的原因也清楚了——✅ 实测归档 `data.xp3` 里**同时存在**：

| 条目 | 大小 | 谁在用 |
|---|---|---|
| `system\Initiallze.tjs`（两个 l，游戏自带的真初始化） | **26,592 B** | 会话 1：`startup.tjs` 正常跑完，走这条 |
| `system\Initialize.tjs`（拼写正确，引擎的兼容兜底） | **1,300 B** | 会话 2：`startup.tjs` 失败后才走这条 |

我此前（D42/D53/D55）把 1300 B 的 `Initialize.tjs` 当成「Initialize 被跑了两次」，**方向错了**：两次是「兜底 + 它内部再 exec」的结果，不是根因。

---

## 1. 已推翻的旧结论（必须从文档里划掉，避免后人重走）

| 旧结论（我写的） | 现状 | 证据 |
|---|---|---|
| 「预处理器 `@set(PACKED=1)` 守卫跨会话残留」 | ❌ 推翻 | 会话 1 根本不跑 1300 B 的 `Initialize.tjs` |
| 「失败对象是 KAG 上下文对象」 | ❌ 未证实 | 失败发生在兜底脚本里，对象归属还没确认，先不猜 |
| 「删成员重试 / IGNOREPROP 覆盖可以修」 | ❌ 两次实测 305 次自递归 | `#48`/`#49` 已回滚 |
| `#47` 探针「只读」 | ❌ **有副作用** | `#47` 对 `debugWindowEnabled` 做 4 次 `PropSet` + 1 次 `DeleteMember`（build_krkr2_ios.sh 3736–3803） |
| 「dlclose 之后 static 重置」 | ❌ 推翻 | exec2 序号 #1→#284 连续，同一进程两次会话 |

---

## 2. P0：先拿到「被吞掉的 startup.tjs 异常原文」（唯一必须做的一步）

### 2.1 为什么必须先做这个

现在所有推测都建立在「startup.tjs 为什么失败」上，而这段异常**只写 spdlog，不进 App 日志**（✅ 源码确认，且 spdlog 在该 TU 输出不到 `last_launch.log`——这是我们早就踩过的坑）。所以继续改逻辑都是盲修。

### 2.2 具体改动（只加打点，不改行为）

在 `cpp/core/base/ScriptMgnIntf.cpp` 的 `TVPExecuteStartupScript()` 里，三个 catch 分支各追加一次落盘：

```cpp
// [DSH-ERR-DUMP] 只写文件，不改控制流
static void dshDumpStartupError(const char *tag, const ttstr &msg, const ttstr &trace) {
    const char *home = std::getenv("HOME");
    std::string dir = std::string(home ? home : ".") + "/Documents/dumped";
    std::filesystem::create_directories(dir);
    if (FILE *f = std::fopen((dir + "/startup_error.txt").c_str(), "a")) {
        std::fprintf(f, "[%s] msg=%s\n  trace=%s\n", tag,
                     msg.AsStdString().c_str(), trace.AsStdString().c_str());
        std::fclose(f);
    }
}
```

- `catch(const TJS::eTJSScriptError &ex)` → `dshDumpStartupError("scriptErr", ex.getMessage(), ex.GetTrace())`
- `catch(const TJS::eTJS &ex)` → `dshDumpStartupError("tjs", ex.getMessage(), "")`
- `catch(...)` → `dshDumpStartupError("unknown", "(non-TJS exception)", "")`

同时在同一函数里写一行状态快照（只读）：

```
[state] TVPStartupSuccess=<0/1> TVPSystemUninitCalled=<0/1> has_system_Initialize=<0/1> session_seq=<n>
```

### 2.3 验收

`REOPEN_LOOP=1` 跑一次，`dumped/startup_error.txt` 出现会话 2 的异常原文（含 block 名与行号）→ **这就是根因的第一手材料**。

### 2.4 回滚

只增不改：删掉 `#52` 补丁段落即恢复原状；无行为影响。

---

## 3. P0-2：先给探针止血（诊断不能改被测状态）

| 项 | 动作 | 理由 |
|---|---|---|
| `#47`（每会话 global 指纹） | **改成只读**：只 `PropGet` 读 has/type，**删掉 4 次 `PropSet` 与 `DeleteMember`**；并加 `LILAS_PROBE_GLOBAL` 门控（默认关） | 它现在会删掉 `debugWindowEnabled`，等于自己制造了会话 2 的差异 |
| `#43`（tick 版 `dshProbeGlobalOnce`） | 删除（已被 `#45` 取代，死代码在热路径） | 减少噪声 |
| `#46` | 保留（只读，写失败时记录） | 有效证据源 |
| `#50`/`#51` | 保留（只读，记录执行顺序） | 有效证据源 |
| `dumped/` | 每次启动清空（App 侧，`LilaSGalApp` 或 `ShinkiEngineSession` 启动时删目录） | 避免多次运行数据混杂（Claude P0-4） |

**顺序**：先做 P0-2 的 `#47` 只读化，再做 P0-1 的异常落盘——否则会话 2 的现场仍被 `#47` 污染。

---

## 4. P1：拿到真因之后的修法分支

| 如果 `startup_error.txt` 显示 | 说明 | 修法 |
|---|---|---|
| `Member … not found` / `Class … not registered`（缺插件、缺类） | 会话 2 的**插件注册/类注册**没重做 | 在 `TVPBeginSystemSession()`（`#31` 处）或 `TVPInitScriptEngine()` 后重新登记；查 `NCB_PRE_REGIST_CALLBACK` 是否只跑一次 |
| `Cannot open storage …`（缺文件） | 会话 2 的**归档/storage 挂载**丢了 | 查 `TVPOpenArchive` 生命周期；会话开始时重新挂载 |
| `Invalid operation for Read-only … [member=xxx]`（别的成员） | 与本次同类的「属性残留」 | 定位那个成员的生产者，会话开始复位 |
| 其它（null 访问、颜色/字体资源） | 见 trace 的具体脚本行 | 对应子系统单独修 |

**共同点**：大概率落在「会话级静态量未复位」这一类。已知候选（待 `#52` 快照验证）：
- `TVPStartupSuccess`（✅ 已确认在 `ScriptMgnIntf.cpp:959` 是全局 bool，每会话开头会置 false，问题不大）
- `TVPSystemUninitCalled`（📄 Claude 说只置 true 不复位，需核实）
- `TVPCauseAtExit` / `TVPAtExitInfos`（`#31` 已清过一次）
- 插件/类注册表（`ncbAutoRegister`、`PluginStub`）

---

## 5. P2：验收与收尾

1. `REOPEN_LOOP=2` → 两次 `open() OK`（日志两行）
2. 连续进出 5 次不崩、内存不持续涨
3. A2 改为 ✅，`GameSessionKeeper` 降级为可选优化（不再默认依赖）
4. 更新 `ENGINE-ACCEPTANCE.md` 与本方案的状态，changelog 记一条，附日志

---

## 6. 与 Claude 计划书的关系

我**采纳** `QK-ROADMAP.md` 的骨架：M0 止血 → M1 二次进入 → M2 会话生命周期 → M3 krkr2 8 项 → M4 Rust 内核 → M5 其余引擎 → M6 构建工程化 → M7 新引擎 → M8 发版。

差异（我的调整）：

| 项 | Claude | 我 |
|---|---|---|
| M1 第一步 | 「spdlog 接文件 sink → 看 startup.tjs 异常」 | **直接 `fprintf` 落盘**（更快、更可靠；sink 接入是工程化 M6 的活） |
| M1 第二步 | 「核实 `TVPStartupSuccess` 等静态量」 | 先做 `#47` 只读化再取证（否则现场被污染） |
| ONS / GPL | 作为「有记录的例外」 | **同意**，但必须独立 framework + 源码公开 + 授权声明齐全才准进包；出事先摘模块 |
| 编号 | changelog 用 `Q<n>` | `Q<n>` 归 Claude，`D<n>` 归我，避免冲突；两份都在 `docs/` |

---

## 7. 风险与回滚

| 风险 | 处置 |
|---|---|
| `#52` 打点影响启动时序 | 只在 catch 里写文件，不动控制流；失败也不抛 |
| `#47` 只读化后丢失旧证据 | 旧数据已入库（D46/D53），以 `startup_error.txt` 为准 |
| 兜底路径本身就是上游 bug | 允许在补丁里把 `system/Initialize.tjs` 兜底改为「记录并跳过」，但**只有在拿到 startup 真错之后**才评估 |
| 磁盘 | 构建后清 `cargo-target`（`PROJECT-MANUAL.md` 5.4） |

---

## 8. 今天就要做的三件事（执行序）

1. **P0-2**：`#47` 只读化 + 门控；删 `#43`；启动清空 `dumped/`
2. **P0-1**：`#52` startup 异常落盘 + 状态快照
3. 构建 → `REOPEN_LOOP=1` → 读 `startup_error.txt` → 按第 4 节分支定修法

**不做的**：不再对 `debugWindowEnabled` 做任何写操作（`#48`/`#49` 的教训）。

---

## 9. 执行进展（2026-12-10 00:0x 更新）

### 已有结论（证据链）

1. `startup.tjs` 在会话 2 抛 `Accessing to nullptr object`（`#52` 落盘，pid + trace 齐全）。
2. 抛出点是 `KAGWindow_createMyMenus`，读的成员是 `MenuItem`，而 **objthis = 0x0**（`#53`）。
3. 反汇编证明：`MainWindow.tjs` 的 `KAGWindow` 构造器 → `KAGWindow_createMenus` → `KAGWindow_createMyMenus` 这条链上，每一层都是 `chgthis %x, %-1`，所以 **null 的源头是 `KAGWindow` 构造器被调用时 this 就是 null**。
4. 兜底路径随后执行 `system/Initialize.tjs`（1,300 B），它写 `debugWindowEnabled` 撞只读 —— 这是**次生现象**。

### 下一步（唯一动作）

在 TJS `CALL` 指令上做**只读**探针：目标名为 `KAGWindow` 时记录 `objthis` 与调用点序号 → 得到「谁在会话 2 用 null this 调 KAGWindow」。之后再决定修法（脚本语义 or 会话状态）。

---

## 10. 2026-12-10 01:4x 更新：`new` 排除，锁定 `class 上下文 null objthis`

- `#56` 实测：会话 1/2 的 `NEW class=KAGWindow` 都拿到非空 `dsp` → **`new` 不是问题**。
- 现象改为：`ENTRY-NULL this=… ctx=7`（class 上下文）成片出现，随后 `%-2.*MenuItem` 读空 proxy → `Accessing to nullptr object`。
- 代码位置：`tTJSInterCodeContext::FuncCall` 里只有 `ctTopLevel` 在 `objthis == nullptr` 时回退到 global；`ctClass` 等分支**原样透传 objthis**，所以任何一处以 null 调进来都会一路 null。
- 下一步（探针已就位）：在 `#56` 的 `ENTRY-NULL` 行上加 `Block->GetName()` 与调用序号，定位「第一个以 null 进入 class 上下文的调用者」。
- 契约：`engines/manifest.json` 已给 krkr 标 `reentrant: false`，宿主持保活作为正式方案。
