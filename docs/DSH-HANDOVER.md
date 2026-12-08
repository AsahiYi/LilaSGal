# DSH/苏苏 夜间工作交接（2026-12-08 23:55 → 2026-12-09 10:30）

> 给 Neon：这一夜我在你的工程里改了什么、为什么改、怎么验、还剩什么。所有代码注释带 `[DSH-...]` 前缀，`git log --grep='\[dsh\]'` 可看全部提交；详细逐条记录见 `docs/DSH-CHANGELOG.md`（D1~D34）与 `YiyiYimemory.md`（`20261209-1`~`-30`）。

---

## 1. 交付物

| 产物 | 位置 |
|---|---|
| IPA **0.2.0 (11)** | `out/LilaSGal-unsigned.ipa`（88,065,574 B，sha256 `8aab57d0…35c2`），LAN：`http://192.168.86.2:8800/LilaSGal-unsigned.ipa` |
| 引擎产物 10 个 | `out/engines/<fw>-ios-arm64.tar.gz` + `<fw>-ios-sim-x86_64.tar.gz`（krkr2 / siglus_rs / ethornell_rs / rfvp / sena_rs） |
| 构建/接线手册 | `docs/ENGINE-BRINGUP.md`（引擎矩阵、VM 前置依赖、补丁清单、自检用法、已知坑） |
| 变更记录 | `docs/DSH-CHANGELOG.md` D1~D34 |

---

## 2. krkr2 二次进入：修到哪了

**结论**：不是 teardown 丢状态，也不是 framework 卸不掉，而是**同一进程里第二次跑游戏 `startup.tjs` 会失败**（`override.tjs → KAGWindow_createMyMenus` 访问 null），随后引擎走 fallback `system/Initialize.tjs` 才撞上「`System.debugWindowEnabled` 只读」。

四组对照实验（都可用 `LILAS_SIM_REOPEN_LOOP` 5 秒复现）：

| 实验 | 开关 | 第二次 open |
|---|---|---|
| A 默认 | — | ❌ 只读属性（status=7） |
| B 跳过 uninit | `LILAS_SKIP_UNINIT=1` | ❌ 同上 |
| C B + 不卸载 core（真复用） | `+ LILAS_NO_EVICT=1` | ❌ 同上 |
| D 只销毁 VM | `LILAS_UNINIT_VM_ONLY=1`（`[DSH-PATCH-30]`） | ❌ 同上 |

已修掉的层级（每层都用复现器验证过）：

| 补丁 | 修了什么 |
|---|---|
| `[DSH-PATCH-31]` | `TVPBeginSystemSession()` 清空 `TVPAtExitInfos`：会话级 at-exit 回调不再重复执行 |
| `[DSH-PATCH-32]` | `TVPInitDirectSound()` 复位 `TVPDirectSoundShutdown`：音频可在新会话重新初始化 |
| `[DSH-PATCH-35]` | `tTVPApplication::Run()` 打点，定位到崩溃在 `SystemWatchTimerTimer()` 内 |
| `[DSH-PATCH-36]` | 新增 `TVPResetWindowSession()`（清 `TVPWindowVector` + `TVPMainWindow`），**消除 SIGSEGV** |

**兜底方案（已进 0.2.0）**：`ios/LilaSGal/Engine/GameSessionKeeper.swift` —— 返回游戏库时**不销毁引擎**，只 `setPaused(true)` 并把会话 + security-scope 交给 keeper；再进同一游戏用 `init(adoptedSession:)` 注入同一个会话直接 resume。只有切游戏 / App 被杀才真正 stop。代价是退出后仍占约 600 MB。

**要根治还缺**：游戏 `data.xp3` 里 `system/Initialize.tjs` / `override.tjs` 的**原文**。该包是 PackinOne 加密的非标准 XP3（我的标准 XP3 解析器在 chunk 头就失败）。两条路：① 用引擎自身的 XP3 读取能力写个 dump 工具；② 你手上有解包版本就直接给我。

---

## 3. 其余四个引擎

| 引擎 | 框架 | 端到端 | 说明 |
|---|---|---|---|
| siglus_rs | ✅ | **✅ 跑通** | 用仓库自带 fixture 造最小工程（`tools/emit_siglus_probe.rs`）：`open() OK raster=1280x720`，场景执行完整、`TIMEWAIT` 能让画面停住 |
| ethornell_rs | ✅ | 待真游戏 | 仓库无工程级 testdata |
| rfvp | ✅ | 待真游戏 | 同上（只有 `Vfs::add_pack_bytes` 级 fixture） |
| sena_rs | ✅ | 待真游戏 | 同上（只有反汇编/操作码 fixture） |

**五个引擎在模拟器里全部 `dlopen` 成功且 ABI 就位**（`LILAS_SIM_ENGINE_SELFTEST=1`，见下）。

---

## 4. 新增的四个模拟器测试钩子（真机也能用，只需换成 Xcode scheme 的环境变量）

```bash
SIMCTL_CHILD_LILAS_SIM_ENGINE_SELFTEST=1   # 五个引擎 dlopen + dlsym(shinki_emu_query) 自检
SIMCTL_CHILD_LILAS_SIM_AUTO_GAME=星光       # 启动后自动开这个游戏
SIMCTL_CHILD_LILAS_SIM_AUTO_MODAL=1        # 自动确认「提示类」弹窗
SIMCTL_CHILD_LILAS_SIM_RESCAN=1            # 强制重扫游戏库（新拷贝的游戏不用手点刷新）
SIMCTL_CHILD_LILAS_SIM_REOPEN_LOOP=2       # 自动「进→退→再进」循环，复现二次进入问题
SIMCTL_CHILD_LILAS_SIM_KEEPALIVE_TEST=1    # keep→adopt 会话交接链路
SIMCTL_CHILD_LILAS_SKIP_UNINIT=1 / _NO_EVICT=1 / _UNINIT_VM_ONLY=1   # krkr2 teardown 诊断开关
```

---

## 5. 我碰过宿主代码的地方（都很小，逐条可回滚）

| 文件 | 改动 |
|---|---|
| `ios/LilaSGal/Engine/ShinkiEngineSession.swift` | `evictAll()`（dlclose）、`stop()` 里会话级清理、`runBundledEngineSelfTest()` |
| `ios/LilaSGal/Engine/GameSessionKeeper.swift` | **新增**：会话保活 |
| `ios/LilaSGal/Player/PlayerContainerView.swift` | `init(adoptedSession:)`、`keepSessionForLater()`、`adoptKeptSessionIfAvailable()`、模拟器钩子（loop / keepalive-test） |
| `ios/LilaSGal/App/LilaSGalApp.swift` | `.task` 里两个钩子（selftest / rescan） |
| `ios/LilaSGal/UI/LibraryView.swift` | 传 `adoptedSession:` |
| `ios/LilaSGal/UI/SettingsView.swift` | 「自动确认游戏提示」卡片（**UI 归你重做**，代码里有 `TODO(Neon)`） |
| `rust/lilas-core/src/detector.rs` | `Scene/` 扫描白名单、`rel` 路径判断、`Gameexe.ini+Scene/*.x → siglus 60 分` |
| `rust/lilas-core/tests/detect_probe.rs` | **新增**：`LILAS_DETECT_DIR=<dir> cargo test --test detect_probe -- --nocapture` |
| `scripts/build_krkr2_ios.sh` | `#24` 缓存 192MB（含源码断言）、`#26/#27/#28/#29/#30/#31/#32/#33/#34/#35/#36` 诊断与修复、`#37` 已回滚（留标记） |
| `scripts/build_shinki_rust_engine_ios.sh` | `E1`~`E10`：py3.9 降级、iOS 交叉白名单、目标切换、JDK/py312 接入、rustup 容错、离线 fetch、架构感知校验、siglus wgpu limits |
| `tools/emit_siglus_probe.rs` | **新增**：造 siglus 最小可运行工程（含 TIMEWAIT 版本） |

---

## 6. VM 环境（我装的，你以后会用到）

| 依赖 | 路径 | 为什么 |
|---|---|---|
| Temurin JDK 17 | `~/tools/jdk/Contents/Home` | ethornell 的 `ruffle_core` build.rs 要 javac |
| CPython 3.12.16 | `~/tools/py312` | vcpkg 的 `vcpkg-tool-meson` 要求 python ≥ 3.10 |
| rustup 垫片 | `~/tools/bin/rustup` | `core-ci.py` 会跑 `rustup toolchain/target install`，离线时直接返回 0 |
| Metal Toolchain | `xcodebuild -downloadComponent MetalToolchain` | 缺了会报 `cannot execute tool 'metal'` |

**磁盘纪律**：每个引擎编完立刻 `rm -rf build/engines/<id>/cargo-target`（每个 2~3 GB）；写满后 git/vcpkg/rustc 会以各种莫名错误失败。

---

## 7. 建议的下一步（按价值排序）

1. **给我一份 krkr2 游戏的解包脚本原文**（或允许我写引擎侧 dump 工具）→ 收掉二次进入根因，然后把 `GameSessionKeeper` 降级成可选
2. 任选一个 ethornell / rfvp / sena 的真游戏丢进 `Documents/Games` → 三家逐个跑通
3. 设置页那张「自动确认游戏提示」卡片按你的视觉重做（逻辑已就绪，默认关）
4. 把 `docs/ENGINE-BRINGUP.md` 里「已知坑」抄进 CI 的 README，避免下一个人重踩
