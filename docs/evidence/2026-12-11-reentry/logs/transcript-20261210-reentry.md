# 失败运行的证据复述（TRANSCRIPT）

> **这是复述，不是文件拷贝。** VM 当前关闭，`Documents/dumped/*` 与 `Logs/last_launch.log` 的原始文件取不出来；以下内容是苏苏在会话中**实际读到**的日志与探针输出，逐字复述。
> 每个小节都标了：来源文件、采集时使用的探针、能确定到什么程度。
> 统一头：`date=2026-12-10/11 · game=CafeStella · target=sim-x86_64 · ipa=0.2.2 (13) · 91528bc2… · reopen=1 (2 sessions)`

---

## 1. `Logs/last_launch.log`（尾部，会话 2 前后）

来源：App 容器 `Documents/Logs/last_launch.log`，由 App + 引擎 spdlog 写入。
可信度：**高**（原文逐行引用）。

```
Loading Plugin: layerExDraw.dll Success
[ERR][core] Loading Plugin: AlphaMovie.dll Failed
[INFO][core] Loading Plugin: motionplayer.dll Success
[INFO][core] Loading Plugin: windowEx.dll Success
[INFO][core] Loading Plugin: csvParser.dll Success
[ERR][core] Loading Plugin: kztouch.dll Failed
[ERR][core] Loading Plugin: gamepad.dll Failed
[ERR][core] Loading Plugin: wfBasicEffect.dll Failed
[ERR][core] Loading Plugin: wfTypicalDSP.dll Failed
[ERR][core] Loading Plugin: proxyfs.dll Failed
[ERR][core] Loading Plugin: wuvorbis.dll Failed
[ERR][core] Loading Plugin: wuopus.dll Failed
[INFO][core] SHINKI_EMU_KRKR_DBG SetDrawDeviceObject win=0x... dd=0x...
[INFO][plugin] initPsbFile
[INFO][core] Loading Plugin: psbfile.dll Success
[INFO][plugin] load psb file: common.pimg
[WARN][core] SHINKI_EMU_KRKR_DBG startup.tjs threw scriptErr=... trace=override.tjs(1)[(function) KAGWindow_createMyMenus] <-- override.tjs(1)[(function) KAGWindow_createMenus] <-- mainwindow.tjs(1)[(function) KAGWindow] <-- initiallze.tjs(1)[(top level script) global] <-- startup.tjs(1)[(top level script) global]
[INFO][core] SHINKI_EMU_KRKR_DBG executing fallback system/Initialize.tjs
[ERR][core] SHINKI_EMU_KRKR_APP_EXCEPTION <游戏标题>
[INFO][core] KRKR_HOST_MODAL request_id=2 caption=ios message=<游戏标题>
```

关键点：

- **插件加载失败的名单**里明确有 `gamepad.dll`、`kztouch.dll`、`wfBasicEffect.dll`、`proxyfs.dll`、`AlphaMovie.dll`、`wuvorbis.dll`、`wuopus.dll`。
- `startup.tjs` 的异常是**被上游吞掉**的（只进 spdlog），随后 `executing fallback system/Initialize.tjs`。
- 会话 1 同一日志里是 `open() OK raster=1920x1080 stride=7680 fmt=1`；会话 2 是 `open() FAILED status=7 msg=[KRKR_NATIVE] KRKR_NATIVE_EXCEPTION`。

> 注：`spdlog` 在 `tTVPApplication::Run()` 与 `tjsInterCodeExec.cpp` 里**不进** App 日志，所以这些位置的诊断必须靠下面那些 `FILE*` 文件。

---

## 2. `dumped/startup_error.txt`（`[DSH-PATCH-52]`）

来源：`startup.tjs` 抛异常时由补丁直接落盘。可信度：**高**。

严格语义（当前 0.2.2 正式包）：

```
[scriptErr] pid=<pid>
msg=Accessing to nullptr object
trace=override.tjs(1)[(function) KAGWindow_createMyMenus] <-- override.tjs(1)[(function) KAGWindow_createMenus] <-- mainwindow.tjs(1)[(function) KAGWindow] <-- initiallze.tjs(1)[(top level script) global] <-- startup.tjs(1)[(top level script) global]
```

带 `#69`（空帧槽回退 global）的实验构建：

```
[scriptErr] pid=<pid>
msg=Member "count" does not exist
trace=startup.tjs(1)[(top level script) global]
```

带 `#62`（null 读 → void，已回滚）的实验构建：

```
msg=Cannot convert the variable type (() to Object)
trace=（同上 createMyMenus 链）
```

**含义**：失败点随补丁前移：`MenuItem`（原始）→ `ShortCutInitialPadKeyMap`（`#69` 后）→ `count`（`#70` 后）。

---

## 3. `dumped/readfail.txt`（`[DSH-PATCH-68]`）

来源：`GetPropertyDirect` 里 `PropGet` 失败时落盘（`hr / member / obj / objthis / ip / ty`）。可信度：**高**。

```
hr=-1001  member=ShortCutInitialPadKeyMap  obj=0x6000033a40a0  objthis=0x0  ip=2  ty=1
hr=-1001  member=ShortCutInitialPadKeyMap  obj=0x60000741b520  objthis=0x0  ip=2  ty=1
```

`#69` 生效后：

```
hr=-1001  member=count  obj=0x60000331a120  objthis=0x600003364500  ip=741  ty=1
```

`hr=-1001` = `TJS_E_NULLACCESS`；`ty=1` = `tvtNull`。

---

## 4. `dumped/nullread.txt`（`[DSH-PATCH-53]`）

来源：`GetPropertyDirect` 里「对象闭包为空」的读取。可信度：**高**（后期版本加了寄存器快照）。

```
null-object read member=MenuItem objthis=0x0 flags=0 code1=40 code2=20 code3=40 tgt_ty=1 ra_m2ty=1 ra_m1ty=1
```

早期版本（带对象指针）：

```
null-object read member=MenuItem objthis=0x0 flags=0 ra_m2ty=1 ra_m2obj=0x6000005fd2a0 ra_m1ty=1 ra_m1obj=0x600003358dc0
```

**含义**：崩溃那次读的目标寄存器是 `%20`（`code2=20`，正号＝本地变量区），类型 `tvtNull`；`%-2`（objthis-proxy）与 `%-1` 也同时是 `tvtNull` 且带着陈旧指针。

---

## 5. `dumped/nullthrow.txt`（`[DSH-PATCH-67]`）

来源：`TJSThrowNullAccess()` 里记录返回地址 + `dladdr` 解析。可信度：**高**。

```
throw#1 ret=0x12a9c08e0 off=0x1a508e0 sym=shinki_krkr2__ZNK3TJS20tTJSInterCodeContext17GetPropertyDirectEPNS_11tTJSVariantEPKij
```

**含义**：`Accessing to nullptr object` 是 **`GetPropertyDirect`（属性读取）** 里抛的，不是调用路径。这条否掉了「引擎 `new` 丢 objthis」的整条主线。

---

## 6. `dumped/padmap_shim.txt`（`[DSH-PATCH-70]`）

```
seeded ShortCutInitialPadKeyMap
```

**含义**：垫片确实执行了（把 `ShortCutInitialPadKeyMap` 塞成空 `Dictionary`）。但失败点只是前移到 `.count`。

---

## 7. `dumped/globalfb.txt`（`[DSH-PATCH-69]`）

规模：**94 行**。成员频次：

```
  10  Storages
   8  System
   5  Scripts
   3  ltOpaque
   3  ltAlpha
   3  WIN32Dialog
   3  Debug
   2  ltSubtractive
```

行格式：`global-fallback member=<名字> reg=<寄存器> ip=<指令偏移>`

**含义**：`#69`（空帧槽读全局 → 回退 global 对象）在真实运行里触发 94 次，说明这条路径确实是热路径；`ShortCutInitialPadKeyMap` 那一关因此被推过去。

---

## 8. `dumped/menuread.txt`（`[DSH-PATCH-65]`）

规模：会话 A（只 `AUTO_GAME`）**696 行**，会话 B（含强制重进）**696 行** —— **两会话行数相同**。
字段：`ip=<指令偏移> c2=<对象寄存器> ty=<变体类型> obj=<闭包对象> ctx=<上下文指针>`

ip 分布（两会话一致）：

```
258  ip=8     ty=1
258  ip=2     ty=1
131  ip=22    ty=1
 40  ip=77    ty=1
  4  ip=175   ty=1
  3  ip=0     ty=1
  1  ip=6135  ty=1
  1  ip=112   ty=1
```

尾部样本：

```
ip=22 c2=60 ty=1 obj=0x60000338c140 ctx=0x10d092450
（连续多行相同）
```

**含义**：**读 `MenuItem` 时类型恒为 `tvtNull`，会话 1 也一样** → 「`MenuItem` 未注册」这条假设被否掉；两会话执行的指令序列相同。

---

## 9. `dumped/gpdnil.txt`（`[DSH-PATCH-59]`，需 `LILAS_PROBE_GPD=1`）

规模：**158,766 行**（注意：这个量级本身就改变时序，会掩盖崩溃，见 D65）。
按成员名过滤 `MenuItem` 的 ip 分组：

```
258  ip=8     c1=20   c2=-40   c3=20
258  ip=2     c1=40   c2=20    c3=0
131  ip=22    c1=80   c2=60    c3=40
 40  ip=77    c1=60   c2=-40   c3=120
  4  ip=175   c1=80   c2=-40   c3=240
  3  ip=0     c1=20   c2=-40   c3=0
  1  ip=6135  c1=280  c2=260   c3=11000
  1  ip=112   c1=80   c2=-40   c3=280
```

**含义**：这就是「崩溃那条指令的 ip」候选集。**需要 VM 起来后用 `tjs2dec` 把 ip 对上具体语句**（见 `tjs/README.md`）。

---

## 10. `dumped/newtrace.txt`（`[DSH-PATCH-56]`）

规模：**4,178 行**。内容有两类：

```
NEW class=KAGWindow dsp=0x600003329860      ← 会话 1 实例化成功
NEW class=KAGMenuItem dsp=0x600003368820    ← 随后逐个造菜单项
...
ENTRY-NULL this=0x13869bbf0 ctx=7 block=<脚本名> caller=<上一个进入的上下文>
```

`ENTRY-NULL` 的去重统计（**两会话同样存在**）：

```
722  kaglayer.tjs      <- animkaglayer.tjs
684  buttonlayer.tjs   <- buttonlayer.tjs
583  animkaglayer.tjs  <- buttonlayer.tjs
324  kaglayer.tjs      <- msghack.tjs
172  mainwindow.tjs    <- mainwindow.tjs
 60  initiallze.tjs    <- mainwindow.tjs
 56  conductor.tjs     <- mainwindow.tjs
```

**含义**：「class 上下文以 null objthis 进入」是**常态**，不是异常特征（这条否掉了 `#55` 方向）。

---

## 11. `dumped/exec2.txt`（`[DSH-PATCH-51]`）

规模：会话 A **144 行**；含强制重进的 B **283 行**。
关键脚本的解析路径（A/B 完全一致）：

```
#51  Menus.tjs       → data.xp3>system/menus.tjs
#57  MainWindow.tjs  → patch.xp3>mainwindow.tjs
#68  Override.tjs    → data.xp3>sysscn/override.tjs
（会话 2：）
#195 Menus.tjs       → data.xp3>system/menus.tjs
#201 MainWindow.tjs  → patch.xp3>mainwindow.tjs
#212 Override.tjs    → data.xp3>sysscn/override.tjs
```

**含义**：两会话**执行了同一批脚本、从同一归档解析**，差异不在「执行了什么」。

---

## 12. `dumped/dbgwin.txt`（`[DSH-PATCH-47]`，只读版、env 门控）

只有 1 行（会话 1 的 tick 时机）：

```
global=0x600003358280 has=0 type=4 pid=<pid> MenuItem=0(ty1) KAGWindow=0(ty1)
```

**含义**：会话 2 在 tick 之前就崩了，所以这个探针只能看到会话 1；`MenuItem`/`KAGWindow` 在 global 上的 `PropGet` 返回 `rc=0` 但类型 `tvtNull`。

---

## 13. `dumped/setfail.txt`（`[DSH-PATCH-46]`）

```
hr=-1007  name=debugWindowEnabled  obj=0x60000348ae40  objthis=0x0  flags=512
```

`hr=-1007` = `TJS_E_ACCESSDENYED`；`flags=512` = `TJS_MEMBERENSURE`（`spde` 用的标志）。
**含义**：这是**兜底脚本** `system/Initialize.tjs` 写只读属性时的现场，属次生现象，不是首因。

---

## 14. `dumped/exec.txt`（`[DSH-PATCH-50]`，执行计数）

计数从 `#1` 连续到 `#284`，**跨两个会话不归零** → `dlclose` 并未真正卸载 framework（与 Claude 在 QK-REVIEW 中的判断一致）。

---

## 15. `dumped/callring.txt`（`[DSH-PATCH-54]`）

**空文件（未命中）**。原因：环形缓冲用 `Block->GetName()` 取到的是**脚本文件名**而不是函数名，插件/原生帧也没有名字。该探针已被判定为无效，可删。

---

## 16. 与会话 1 的对照结论（供定位用）

| 观察 | 会话 1 | 会话 2 |
|---|---|---|
| `open()` | OK 1920×1080 | FAILED status=7 |
| 脚本执行序列 | Menus/MainWindow/Override (#51/#57/#68) | 同 (#195/#201/#212) |
| 归档解析路径 | data / patch / data | 完全相同 |
| `MenuItem` 读类型 | 全部 `tvtNull` | 全部 `tvtNull` |
| class 上下文 null objthis | 常态 | 常态 |
| 首个失败成员 | —— | `ShortCutInitialPadKeyMap`（`#69` 后）→ `count`（`#70` 后） |
| 插件加载 | 有失败名单（含 `gamepad.dll`） | 同 |
