# LilaSGal 完整操作手册（PROJECT-MANUAL）

> 版本 2026-12-09 · 作者：DSH（苏苏）· 面向：第一次接手本项目的 AI（Claude）或工程师
> **这份是"照着做就能动"的手册**，包含所有绝对路径、命令、约定、坑。上一版 `PROJECT-BRIEF.md` 是它的摘要版。
> 不确定某项时：**先看本手册第 12 节的"文件在哪"，再看第 13 节的"怎么取证"**。

---

## 0. 三条最重要的规矩（先记这三条，其余都可以慢慢看）

1. **只在这台 Windows 机器上操作宿主侧**，仓库在 `E:\Antigravity\LilaSGal`；**iOS 构建必须进 macOS 虚拟机**（第 3 节）。
2. **临时文件只放 `D:\deepseekhs\YiyiYi\tmp\`**；**禁止写 C 盘任何位置**（含 `%TEMP%`）；不动 `exam\`、`oci-Yi\` 两个目录。
3. **每轮结束前必须写记录**：仓库里 `docs/DSH-CHANGELOG.md` 追加一条 `D<n>`，个人记忆里 `D:\deepseekhs\YiyiYi\YiyiYimemory.md` 追加一条 `### YYYYMMDD-N [DSH-苏苏] 标题`（格式见第 9 节）。提交信息用 `[dsh]` 前缀并 `git push`。

---

## 1. 项目是什么

iOS 上的 **galgame（视觉小说）启动器**：把多种日式 AVG 引擎编译成 `.framework` 嵌进 App，用统一 C ABI（**Shinki ABI v3**）在运行时 `dlopen` 加载，跑游戏并把帧交给宿主渲染。

- 只有一个目标平台：**iOS**（模拟器 + 真机）。
- 不做游戏分发、不做翻译、不做 Android。
- 引擎源码来自上游开源移植，本项目只做**兼容层/宿主层/构建层**。

---

## 2. 当前状态（2026-12-09 20:20 实测）

| 能力 | 状态 | 证据 |
|---|---|---|
| App 安装 / 启动 / 扫库 / 识别引擎 | ✅ | `Logs/last_launch.log` 头部 |
| krkr2 **首次**进入真游戏 | ✅ | `open() OK raster=1920x1080 stride=7680 fmt=1` |
| krkr2 **返回库后再进** | ❌ | `open() FAILED status=7` + `KRKR_NATIVE_EXCEPTION` |
| 会话保活（绕开上面的 bug） | ✅ 已上线 | `dumped/` 无报错、返回库后 app 内 `keep` 日志 |
| siglus_rs | ✅ 合成工程跑通 | `open() OK raster=1280x720 stride=5120 fmt=1` |
| ethornell_rs / rfvp / sena_rs | ⚠️ 仅打包+ABI | 五引擎自检 `dlopen=ok abi=true` |
| 引擎识别 detector | ✅ 22 个 engine id 可打分 | `rust/lilas-core/src/detector.rs` |
| 交付 IPA | ✅ 0.2.0 (11) | 见第 7 节 |

**8 项验收得分**（定义见 `docs/ENGINE-ACCEPTANCE.md`）：krkr2 **1.5/8**、siglus **2/8**、其余 **0/8**。

---

## 3. 环境与连接（绝对路径）

### 3.1 宿主机（Windows 11）

| 东西 | 路径 |
|---|---|
| 项目仓库 | `E:\Antigravity\LilaSGal` |
| 临时目录（**只用这里**） | `D:\deepseekhs\YiyiYi\tmp\` |
| 个人记忆文件 | `D:\deepseekhs\YiyiYi\YiyiYimemory.md` |
| 项目规则 | `D:\deepseekhs\YiyiYi\AGENTS.md`（与 `D:\deepseekhs\YiyiYi\agy\AGENTS.md` 是 NTFS 硬链接，**原地改**，不要用临时文件替换） |
| SSH 私钥 | `C:\Users\伊\.ssh\reims_vm` |
| VM 磁盘镜像 | `E:\Data\reims-go\data\reims-ctl\vms\macos\disk.qcow2`（虚拟上限 120 GiB，实际占 80 GB） |
| VM 启动器 | `E:\Data\reims-go\runtimes\<hash>\qemu\bin\qemu-system-x86_64.exe`（用户自己开） |
| Clash（VM 上网用） | `D:\clashvpn\Clash Verge\clash-verge.exe`，监听 `127.0.0.1:7897`（**会自己退出**） |
| Python（自带 venv，跑小脚本） | `D:\deepseekhs\YiyiYi\caxa\out\iphone_battery\venv\Scripts\python.exe` |

### 3.2 macOS 虚拟机（所有 iOS 构建都在这里）

```bash
ssh -i C:\Users\伊\.ssh\reims_vm -p 33133 asahi@127.0.0.1
```

| 东西 | VM 内路径 |
|---|---|
| 仓库副本 | `~/LilaSGal` |
| 工具链 | `~/tools/bin`（cmake/ninja/pkg-config/ccache）、`~/tools/jdk/Contents/Home`（JDK17）、`~/tools/py312`（CPython 3.12） |
| Rust | `~/.cargo/bin`（含 iOS target `aarch64-apple-ios` / `x86_64-apple-ios`） |
| krkr2 构建缓存 | `~/.cache/shinki-krkr2-work`（含 `src/`、`vcpkg/`、`report-*/target`，占 9~11 GB） |
| 测试游戏（CafeStella） | `~/SimGames/CafeStella`（含 `data.xp3` 2.7 GB、`patch.xp3`） |
| 引擎产物 | `~/LilaSGal/out/engines/*.tar.gz`（10 个，约 170 MB） |
| 模拟器 App 容器 | 见 3.3 |

**代理（VM 内需要）**：宿主机开反向隧道
```powershell
ssh -i C:\Users\伊\.ssh\reims_vm -p 33133 -R 17897:127.0.0.1:7897 -o ExitOnForwardFailure=yes -N asahi@127.0.0.1
```
VM 内使用 `http_proxy=http://127.0.0.1:17897`。**构建前先探活**：
```bash
curl -s -o /dev/null -w '%{http_code}\n' -x http://127.0.0.1:17897 https://github.com/ --max-time 8
# 200 = OK；000/失败 = Clash 挂了，先重启宿主 Clash 再重建隧道
```

### 3.3 模拟器

| 东西 | 值 |
|---|---|
| 设备 | iPhone 17 / iOS 26.5 |
| UDID | `A484D443-CDB4-4947-974C-745C46922C13` |
| Bundle ID | `com.lilasgal.app` |
| App 容器（**每次 install 会新建 UUID**） | `~/Library/Developer/CoreSimulator/Devices/A484D443-CDB4-4947-974C-745C46922C13/data/Containers/Data/Application/<UUID>/` |
| 取容器路径的命令 | `C=$(xcrun simctl get_app_container booted com.lilasgal.app data)` |
| 游戏放这里 | `$C/Documents/Games/<游戏标题>/` |
| 日志 | `$C/Documents/Logs/last_launch.log`（**每次启动覆盖**） |
| 诊断文件 | `$C/Documents/dumped/{setfail.txt,dbgwin.txt,exec2.txt,exec.txt,probe.txt,ignoreprop.txt,retry.txt}` |

---

## 4. 架构（谁调谁）

```
Swift App（ios/LilaSGal，18 文件 ~7.5k 行）
  ├─ LibraryView            扫库、点进游戏
  ├─ PlayerContainerView    渲染容器、startEngine、keep/adopt 会话
  ├─ ShinkiEngineSession    dlopen + dlsym("shinki_emu_query") + open/control/stop
  ├─ EngineRegistry         发现 Frameworks/ 下的合规 framework
  └─ GameSessionKeeper      会话保活（绕 krkr2 二次进 bug 的兜底）
        │
        ▼  C ABI struct（ios/LilaSGal/Bridge/）
   ┌────────────────────────────────────────┐
   │ krkr2.framework           (C++)        │
   │ siglus_rs.framework       (Rust)       │
   │ ethornell_rs.framework    (Rust)       │
   │ rfvp.framework            (Rust)       │
   │ sena_rs.framework         (Rust)       │
   └────────────────────────────────────────┘
        ▲
        │ 规则打分（识别用，不参与运行）
   rust/lilas-core/src/detector.rs
```

**为什么引擎是 framework 而不是静态库**：可以按需 `dlopen`、按引擎开关、崩溃隔离；代价是含 ObjC 类的 dylib `dlclose` **不会真正卸载**（状态残留，这点在排查 krkr2 二次进入时很重要）。

---

## 5. 构建（全部在 VM 内执行）

```bash
ssh -i <key> -p 33133 asahi@127.0.0.1
cd ~/LilaSGal
export PATH=$HOME/tools/bin:$HOME/.cargo/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
export http_proxy=http://127.0.0.1:17897 https_proxy=$http_proxy ALL_PROXY=$http_proxy
```

### 5.1 krkr2 引擎（C++，最慢，7~10 分钟）

```bash
# 模拟器（x86_64）
LILAS_ENGINE_WORK_DIR=$HOME/.cache/shinki-krkr2-work \
VCPKG_BINARY_SOURCES=files,$HOME/.cache/shinki-krkr2-work/vcpkg-binary-cache,readwrite \
  bash scripts/build_krkr2_ios.sh x86_64-apple-ios

# 真机（arm64）
LILAS_ENGINE_WORK_DIR=$HOME/.cache/shinki-krkr2-work \
VCPKG_BINARY_SOURCES=files,$HOME/.cache/shinki-krkr2-work/vcpkg-binary-cache,readwrite \
  bash scripts/build_krkr2_ios.sh aarch64-apple-ios
```
产物：`out/engines/krkr2-ios-{sim-x86_64|arm64}.tar.gz`

### 5.2 Rust 引擎（siglus / ethornell / fvp / softpal，2~4 分钟）

```bash
LILAS_ENGINE_TARGET=x86_64-apple-ios bash scripts/build_shinki_rust_engine_ios.sh siglus
# 真机：LILAS_ENGINE_TARGET=aarch64-apple-ios
# 其它引擎把最后的 siglus 换成 ethornell / fvp / softpal
```

### 5.3 App 与 IPA

```bash
bash scripts/build_ipa_macos.sh simulator   # → ios/build/simulator/.../LilaSGal.app
bash scripts/build_ipa_macos.sh device      # → out/LilaSGal-unsigned.ipa
xcrun simctl install booted <LilaSGal.app 的绝对路径>
```

### 5.4 磁盘纪律（**必读，违反会导致假报错**）

- 每次引擎构建后立刻清理：`rm -rf ~/LilaSGal/build/engines/*/cargo-target ~/.cache/shinki-krkr2-work/report-*/target`
- 一次全清（可回收 6 GB）：`rm -rf ~/LilaSGal/build/engines`
- 磁盘满时的报错会伪装成：`git index.lock` 损坏 / `vcpkg has crashed` / `rustc rmeta` 失败 / `No space left on device`
- 检查：`df -h /`（VM 只有 80 GiB，需留 ≥5 GiB 才能编 App）

---

## 6. 跑起来 / 测试

### 6.1 环境变量钩子（模拟器用 `SIMCTL_CHILD_` 前缀；真机在 Xcode scheme 里设同名变量）

| 变量 | 作用 | 定义位置 |
|---|---|---|
| `LILAS_SIM_ENGINE_SELFTEST=1` | 逐个 dlopen 五引擎 + dlsym，验证打包/签名/ABI | `ios/LilaSGal/Engine/ShinkiEngineSession.swift`（`runBundledEngineSelfTest`） |
| `LILAS_SIM_AUTO_GAME=<标题>` | 自动打开指定游戏 | `ios/LilaSGal/Player/PlayerContainerView.swift` |
| `LILAS_SIM_AUTO_MODAL=1` | 自动确认提示类弹窗 | 同上 |
| `LILAS_SIM_RESCAN=1` | 强制重扫游戏库 | `ios/LilaSGal/App/LilaSGalApp.swift` |
| `LILAS_SIM_REOPEN_LOOP=<n>` | 自动「进→退→再进」n 次（复现二次进入） | `PlayerContainerView.swift`（`[DSH-SIM-LOOP]`） |
| `LILAS_SIM_KEEPALIVE_TEST=1` | 跑一次 keep→adopt | 同上（`[DSH-KEEPALIVE-TEST]`） |
| `LILAS_PROBE_GLOBAL=1` | 引擎侧每帧把 VM/global 写 `dumped/probe.txt` | `[DSH-PATCH-45]` |
| `LILAS_DUMP_ONCE=1` | 引擎侧一次性 dump storage | `[DSH-PATCH-42]` |
| `LILAS_SKIP_UNINIT` / `LILAS_NO_EVICT` / `LILAS_UNINIT_VM_ONLY` | krkr2 teardown 诊断三开关 | `[DSH-PATCH-29/30]`、`ShinkiEngineSession.swift` |

一条命令启动（模拟器）：

```bash
SIMCTL_CHILD_LILAS_SIM_AUTO_GAME=星光 SIMCTL_CHILD_LILAS_SIM_AUTO_MODAL=1 \
SIMCTL_CHILD_LILAS_SIM_REOPEN_LOOP=1 \
  xcrun simctl launch --terminate-running-process booted com.lilasgal.app
```

### 6.2 拿诊断数据（复制即用）

```bash
C=$(xcrun simctl get_app_container booted com.lilasgal.app data)
cat "$C/Documents/dumped/setfail.txt"     # 属性写入失败现场
cat "$C/Documents/dumped/dbgwin.txt"      # 每会话 global 指纹
cat "$C/Documents/dumped/exec2.txt"       # 脚本执行顺序（TVPExecuteStorage）
grep -nE 'open\(\) (OK|FAILED)|APP_EXCEPTION' "$C/Documents/Logs/last_launch.log" | tail
xcrun simctl io booted screenshot /tmp/shot.png
```

---

## 7. 交付物

| 产物 | 位置 |
|---|---|
| IPA **0.2.0 (11)** | `E:\Antigravity\LilaSGal\out\LilaSGal-unsigned.ipa`，88,065,574 B，sha256 `8aab57d06f61f279021ad849dbb6f8d1f87657c7c0b59c55bb1823c1d61935c2` |
| 局域网下载 | `http://localhost:8800/LilaSGal-unsigned.ipa`（宿主 `192.168.86.2:8800`）。启动方法：在 `E:\Antigravity\LilaSGal\out` 下 `python -m http.server 8800 --bind 0.0.0.0`（**注意目录必须是 `out`，之前起错过目录导致 404**） |
| 引擎 tarball ×10 | VM 内 `~/LilaSGal/out/engines/` |
| 模拟器 framework ×5 | VM 内 `~/LilaSGal/ios/Vendor/SimFrameworks/` |

---

## 8. 引擎矩阵与验收

| 引擎 | 格式 | 打包/ABI | 端到端 |
|---|---|---|---|
| krkr2 | KiriKiri2 / KAG | ✅ | 首次 ✅ / 二次 ❌ |
| siglus_rs | Siglus, RealLive, AVG32, UK2 | ✅ | Siglus ✅（合成工程），其余未验 |
| ethornell_rs | BGI / Ethornell | ✅ | 未验 |
| rfvp | FVP / Favorite | ✅ | 未验 |
| sena_rs | SoftPAL | ✅ | 未验 |

8 项验收定义（`docs/ENGINE-ACCEPTANCE.md`）：A1 启动 / A2 二次进入 / A3 存档读档 / A4 菜单右键 / A5 视频 / A6 字体 / A7 分辨率 / A8 崩溃恢复。
**纪律**：打包 + `dlopen` + ABI **不算**这 8 项；没有截图/日志就只能写「已集成，未验证」。

---

## 9. 记录约定（**必读：Claude 找不到东西多半是因为不知道这些**）

### 9.1 仓库变更日志 `E:\Antigravity\LilaSGal\docs\DSH-CHANGELOG.md`

- 格式：`### D<n> · 一句话结论（时间）` + 表格/代码块证据
- 编号连续递增（当前到 **D55**）
- **失败的尝试也要写**，并标 `ROLLED BACK`（例：`#37`/`#39`/`#41`/`#48`/`#49`）
- 提交信息：`[dsh] 简短英文描述` + changelog 编号

### 9.2 个人记忆 `D:\deepseekhs\YiyiYi\YiyiYimemory.md`

- 追加到文件**末尾**（第 5 节区域）
- 条目标题格式：`### 20261209-56 [DSH-苏苏] 一句话标题`（`[DSH-苏苏]` 或 `[AGT-Neon]`）
- **编号撞号已知**：`20261209-46` 出现过两次（一次是 Rust skill 安装，一次是磁盘三数辨析）；历史不回改，引用时加注
- **编码红线**：UTF-8 **无 BOM** + **CRLF**；用 PowerShell 追加时正文必须用**单引号 here-string**（`@' ... '@`），否则反引号会被转义成控制字符导致文件被判为二进制
- 归档：文件超过 ~400 行或每 20 轮，经用户确认后备份 `.bak` 并迁入 `YiyiYimemory-archive-YYYYMM.md`
- 当前规模：**1243+ 行 / 161+ 条**（已到该考虑归档的量）

### 9.3 代码内标记

- 所有本项目加的补丁/钩子都带 `[DSH-...]` 或 `[DSH-PATCH-<n>]` 注释，可用 `grep -rn "DSH-"` 定位
- 补丁脚本里每段都有 `grep -q ... || exit 1` 自检 + `echo "[krkr2] Verified ..."`

---

## 10. 已知问题：krkr2 二次进入（当前唯一主线）

### 10.1 现象

首次进正常；返回库再进 → `open() FAILED status=7`，App 弹 `KRKR_NATIVE_EXCEPTION`。日志：

```
Invalid operation for Read-only or Write-only property [member=debugWindowEnabled]
@line(1) initialize.tjs
initialize.tjs(1)[(top level script) global]
```

### 10.2 已确认的证据

| 观察 | 数据 |
|---|---|
| 失败现场 | `hr=-1007`(ACCESSDENIED) `name=debugWindowEnabled` `obj=objthis=0x…` `flags=512`(MEMBERENSURE) |
| 失败对象成员 | `System, Scripts, Storages, Plugins, Window, Layer, Debug, debugWindowEnabled, inXP3archivePacked, convertMode` |
| 会话 1 的 global | 该属性存在（type=string），四路 `PropSet` 全 0、`DeleteMember` 也 0 → **可写** |
| 失败对象 vs global | **指针不同** → 不是同一个对象 |
| 脚本执行顺序（`exec2.txt`） | 末尾连续两条 `system/Initialize.tjs`（`#283`、`#284`）→ **会话 2 里它被执行了两次** |
| 强制让写入成功 | `#48`（删成员重试）与 `#49`（IGNOREPROP 覆盖）都导致 **305 次自递归**、连首次进入都卡死 → **两条路都回滚** |

### 10.3 已排除的假设（别再试）

1. framework 卸不掉（`dlclose`）→ 不是
2. 跳过 uninit / 只销毁 VM（`LILAS_SKIP_UNINIT` / `LILAS_UNINIT_VM_ONLY`）→ 不是
3. 脚本 global 只读 → 不是（可写）
4. `System` 对象只读 → 不是（可写）
5. 失败点「删成员+重试」或「IGNOREPROP 覆盖」→ **会让脚本无限自递归，破坏它自己的重入保护**

### 10.4 当前结论

> [Muse 2026-12-11] 已推翻 / 已过时：本节的预处理器守卫残留结论已被 QK-REVIEW.md §3 推翻——会话 1 执行的是游戏自己的 `system/Initiallze.tjs`（两个 l），`system/Initialize.tjs` 是引擎兜底；真错是 startup.tjs 里读 ShortCutInitialPadKeyMap 等缺失插件全局（见 LilaSGalmemory.md §10）。原文保留在下方，仅供追溯。

失败发生在 `system/Initialize.tjs` **第二次执行**时；`@set(PACKED=1)/@set(DEBUG=…)` 这个预处理器守卫在会话 2 里没有起到作用（或它的状态跨会话残留），于是第二次执行仍去写已经变成 closure 的 `debugWindowEnabled`。

**下一步**：给 `exec2.txt` 加**会话分隔标记**（在 `NativeSession::boot()` 里写一行 `=== session N ===`），对比会话 1 与会话 2 里 `system/Initialize.tjs` 的执行次数是否一致。若会话 2 是 2 次、会话 1 是 1 次 → 实锤「守卫状态跨会话残留」，修法转向**会话开始时重置脚本/预处理器状态**（在 `TVPBeginSystemSession()`，见 `[DSH-PATCH-31]` 所在函数），而不是去动属性。

---

## 11. 补丁清单（全部在 `scripts/build_krkr2_ios.sh`，用 python heredoc 改上游源码）

| 编号 | 作用 | 状态 |
|---|---|---|
| `#24` | iOS 图形缓存 192 MB + 断言 | 保留 |
| `#26` | `TVPSystemUninit` 前 GC | 保留 |
| `#27` | `eTJSScriptError::GetTrace` 兼容 | 保留 |
| `#28` | `TJS_E_ACCESSDENYED` 带 `[member=...]` | 保留 |
| `#29`/`#30` | 跳过 uninit / VM-only teardown 开关 | 保留 |
| `#31` | `TVPBeginSystemSession` 清 `TVPAtExitInfos` | 保留（**下一步要在这里加清理**） |
| `#32` | `TVPInitDirectSound` 复位 shutdown 标志 | 保留 |
| `#33`/`#34` | fetch 前 `git cat-file -e`；submodule 失败降 warning | 保留 |
| `#35` | `tTVPApplication::Run` 打点 | 保留 |
| `#36` | `TVPResetWindowSession()` 清窗口静态量（**消除 SIGSEGV**） | 保留 |
| `#37` | 吞掉 access-denied | **已回滚**（KAG 重试死循环） |
| `#38`/`#38b` | System 指针落文件 | 保留 |
| `#39` | storage dump（`TVPOpenStream`） | **已回滚**（API 不匹配） |
| `#40` | storage 可见性探针 | 保留（被 #42 取代） |
| `#41` | dump 调用插入 | **已回滚** |
| `#42` | storage dump（`LILAS_DUMP_ONCE` 门控） | 保留 |
| `#43` | tick 版 global 探针 | 保留 |
| `#44` | Run 版探针 | 被 #45 取代 |
| `#45` | 每帧写 `probe.txt` | 保留 |
| `#46` | `SetPropertyDirect` 失败现场 → `setfail.txt`（**核心**） | 保留 |
| `#47` | 每会话 global 指纹 → `dbgwin.txt` | 保留 |
| `#48` | 删成员+重试 | **已回滚**（305 次递归） |
| `#49` | IGNOREPROP 覆盖 | **已回滚**（同上） |
| `#50` | 统计 storage 脚本执行（`exec.txt`） | 保留 |
| `#51` | 追踪每次 `TVPExecuteStorage`（`exec2.txt`，**当前主力诊断**） | 保留 |

Rust 引擎补丁（`scripts/build_shinki_rust_engine_ios.sh`）：`E1` py3.10 语法降级、`E2` iOS 进交叉白名单、`E3` target 切换、`E4` `JAVA_HOME`、`E5` 架构感知校验、`E6` py312 + `VCPKG_PYTHON3`、`E7` 离线安全 fetch、`E8` rustup 非致命、`E9` 放宽 host 检查、`E10` siglus wgpu `adapter.limits()`（修 iOS `max_inter_stage_shader_variables` 16>15）。

---

## 12. 文件在哪（按"你想干什么"索引）

| 你想… | 去哪 |
|---|---|
| 改 App UI / 播放器 | `ios/LilaSGal/UI/`、`ios/LilaSGal/Player/PlayerContainerView.swift` |
| 改引擎加载/会话 | `ios/LilaSGal/Engine/ShinkiEngineSession.swift`、`EngineRegistry.swift`、`GameSessionKeeper.swift` |
| 改游戏识别规则 | `rust/lilas-core/src/detector.rs`（+ `rust/lilas-core/tests/detect_probe.rs` 调试用） |
| 加/改 krkr2 补丁 | `scripts/build_krkr2_ios.sh`（`grep -n "DSH-PATCH" 该文件` 找锚点） |
| 改 Rust 引擎构建 | `scripts/build_shinki_rust_engine_ios.sh`（`grep -n "DSH-PATCH-E"`） |
| 看历史决策/踩坑 | `docs/DSH-CHANGELOG.md`（D1~D55，**失败尝试都在里面**） |
| 看引擎构建前置/坑 | `docs/ENGINE-BRINGUP.md` |
| 看验收标准 | `docs/ENGINE-ACCEPTANCE.md` |
| 看语言选型评估 | `docs/RUST-REPORT.md` |
| 解 XP3 归档 | `tools/xp3dump4.py`（`python3 tools/xp3dump4.py data.xp3 --list`） |
| 造 Siglus 最小工程 | `tools/emit_siglus_probe.rs`（放进 siglus 仓库 `crates/siglus_scene_vm/tests/` 执行） |
| TJS2 字节码反汇编 | VM 内 `~/tools/bin/tjs2dec disasm <file.tjs>`（来自 `xmoezzz/tjs2Decompiler`） |
| 引擎源码（改之前先看） | VM 内 `~/.cache/shinki-krkr2-work/src/`（`cpp/` 是 C++，`shinki/` 是 Rust 适配层） |

---

## 13. 排查手册（症状 → 原因 → 处理）

| 症状 | 原因 | 处理 |
|---|---|---|
| `open() FAILED status=7` + `debugWindowEnabled` 只读 | 二次进入 bug（第 10 节） | 见第 10.4 |
| 构建报 `Failed to connect to 127.0.0.1 port 17897` | Clash 退出 / 隧道断 | 重启 Clash → 重建 `ssh -R` → `curl` 探活 |
| `cannot execute tool 'metal'` | Metal Toolchain 丢失 | `xcodebuild -downloadComponent MetalToolchain` |
| `No space left on device` / vcpkg crash / rmeta 失败 | 磁盘满 | 清 `cargo-target`、`report-*/target`、`build/engines` |
| 引擎里 `spdlog` 写了但日志里没有 | 该 TU 的输出不进 App 日志 | 改用 `FILE* + fprintf` 写 `Documents/dumped/` |
| 补丁脚本报 `anchor count=2` / `expected unqualified-id` | 锚点不唯一 / 把语句块插到了文件作用域 | 换更长的锚点（连函数签名）；块必须插在函数体内 |
| `simctl` 报 app 不存在 | 未安装或包名不对 | `xcrun simctl install booted <app>`；包名 `com.lilasgal.app` |
| 8800 打开 404 | `http.server` 起在了别的目录 | 结束旧进程，在 `E:\Antigravity\LilaSGal\out` 重起 |
| 游戏重新弹首次提示 | `install` 新建了数据容器 | 正常现象，点确认即可 |

---

## 14. 下一步路线

| 优先 | 任务 | 验收 |
|---|---|---|
| P0 | 给 `exec2.txt` 加会话标记，确认会话 1/2 的 `Initialize.tjs` 执行次数差异 | 数据 |
| P0 | 依数据决定：会话开始时重置脚本/预处理器状态（`TVPBeginSystemSession`） | `REOPEN_LOOP=2` 两次都 `open() OK` |
| P0 | krkr2 A3~A8 手测 | 8 项表填满 |
| P1 | ethornell / rfvp / sena 各一个真游戏 | 三行 0/8 → 起步 |
| P1 | RealLive / AVG32 / UK2 真游戏（同属 siglus framework） | 最便宜增量 |
| P2 | 构建环境固化成镜像/快照 | 不再「一晚挂三次」 |
| P3 | ONS / RenPy / YU-RIS / QLIE 等长尾引擎 | 按实际需求排 |

---

## 15. 交接阅读顺序（给 Claude）

1. 本手册 0~3 节（规矩、现状、环境）
2. `docs/DSH-CHANGELOG.md` 的 **D46 → D55**（最近 10 条 = 当前主线的完整思考过程）
3. `docs/ENGINE-ACCEPTANCE.md`（什么叫"支持"）
4. `ios/LilaSGal/Engine/ShinkiEngineSession.swift` + `Player/PlayerContainerView.swift`
5. `scripts/build_krkr2_ios.sh` 的 `DSH-PATCH-46/47/50/51` 段（看懂当前诊断手段）
6. 动手前先跑一次第 6.2 节取数据命令，确认现场与本文档一致

**不要做的事**：不要重写上游引擎；不要用 spdlog 做新探针；不要在失败点重试写入（#48/#49 已证明会递归）；不要一次改多个变量。

---

*维护约定：本手册与 `docs/DSH-CHANGELOG.md` 同步更新；状态以 changelog 最后一条为准。*
