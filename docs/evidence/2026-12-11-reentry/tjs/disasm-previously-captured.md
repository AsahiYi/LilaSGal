# TJS 反汇编片段（TRANSCRIPT · 之前已捕获）

> `date=2026-12-10 · game=CafeStella · target=sim-x86_64 · ipa=0.2.2 · reopen=1`
> 来源：VM 上用 `tools/xp3dump4.py` 解包 + `tjs2dec disasm` 反汇编（工具链 `xmoezzz/tjs2Decompiler`）。
> **这是之前跑出来的片段，不是这次新生成的。** 这次无法新生成的原因见 `README.md`。

---

## 1. `system/Initiallze.tjs`（26,592 B，游戏真初始化，**两个 l**）

菜单创建链路（`new KAGWindow`）：

```
00003174  global %1
00003176  typeofd %2, %1.*349                  // 检查 typeof kag
00003200  gpd %9, %-2.*353                     // %9 = this.KAGWindow
00003204  new %4, %9(%5, %6, %7, %8)           // 用 new 造窗口
00003214  spde %5.*349, %4                     // kag = 新窗口
```

**要点**：脚本层用的是 `new`，`objthis` 本应非空 → 「引擎 `new` 丢 objthis」不成立（后续 `#56` 实测 `NEW class=KAGWindow dsp=非空` 也印证）。

## 2. `MainWindow.tjs`（**来自 `patch.xp3`**，431,024 B）

`KAGWindow` 构造函数里调用 `createMenus` 的那一段：

```
gpd %1, %-2.*35        // KAGWindow_createMenus
chgthis %1, %-1        // 把 objthis 交给闭包
call
```

## 3. `sysscn/override.tjs`（`data.xp3`，130,544 B）

对象 **87** = `KAGWindow_createMenus`：

```
gpd %2, %1.*5
chgthis %2, %-1
call
```

对象 **72** = `KAGWindow_createMyMenus`，入口第一条就是读成员：

```
gpd %2, %-2.*1         // hasDebugUtil
```

同一函数内与「菜单项集合」相关的指令（**与崩溃现场直接相关**）：

```
gpd %1, %-7.*22                      // count
gpi %1, %-7.%-9                      // 取列表元素
calld %5, %-2.*26                    // getWindowResMenuItem(%1,%2,%3,%4)
calld %0, %-6.*27                    // add(%5)
gpd %3, %-2.*6                       // MenuItem
```

## 4. `system/Initialize.tjs`（`data.xp3`，1,300 B，**引擎兜底**）

可以全文提供（很短），但本轮未导出到仓库 —— 需要的话下一轮从 `xp3-list.txt` 定位后单独拷出。

## 5. 已知的 ip 候选集（与 `logs/transcript` 第 9 节对应）

读 `MenuItem` 的指令 ip（来自 `gpdnil.txt` 过滤）：

```
258×  ip=8      c1=20   c2=-40   c3=20
258×  ip=2      c1=40   c2=20    c3=0
131×  ip=22     c1=80   c2=60    c3=40
 40×  ip=77     c1=60   c2=-40   c3=120
  4×  ip=175    c1=80   c2=-40   c3=240
  3×  ip=0      c1=20   c2=-40   c3=0
  1×  ip=6135   c1=280  c2=260   c3=11000
  1×  ip=112    c1=80   c2=-40   c3=280
```

**下一步要做的对齐**：把上面某个 ip 落到 `override.tjs` 的 `createMyMenus`（对象 72）反汇编里，找出**给该寄存器赋值的那条 `calld`** —— 那一句在会话 2 返回了 null。

---

## 6. 缺什么

| 缺项 | 原因 |
|---|---|
| 上面这些函数的**完整**反汇编（含每条 ip → 语句映射） | 需要 `tjs2dec`；它在 VM 上，本机没有 Rust 工具链 |
| `Initiallze.tjs` 中与菜单初始化相关的**完整一段** | 同上 |
| 会话 1 / 会话 2 在同一 ip 上 `ra[code[2]]` 的对照 | 需要一次带探针的运行（VM 关闭） |
