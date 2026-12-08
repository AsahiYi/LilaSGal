# LilaSGal 引擎接入与构建手册（2026-12-09 · DSH/苏苏）

> 面向「下一个人」：这台 macOS VM 上怎么把 5 个引擎编出来、跑起来、以及已知坑在哪。
> 配套：`docs/DSH-CHANGELOG.md`（每处改动的原因与回滚）、`engines/manifest.json`（pin 的 commit）。

---

## 1. 引擎矩阵（engines/manifest.json）

| id | framework | 语言 | 许可证 | 设备 arm64 | 模拟器 x86_64 |
|---|---|---|---|---|---|
| krkr | `krkr2` | C++ (KiriKiri2) | MIT/Apache + LicenseRef-KiriKiri2 | ✅ | ✅ |
| siglus | `siglus_rs` | Rust (MPL-2.0) | MPL-2.0 | ✅ | ✅ |
| ethornell | `ethornell_rs` | Rust | MPL-2.0 | ✅ | ✅ |
| fvp | `rfvp` | Rust | MPL-2.0 | ✅ | ⏳（vcpkg 依赖需联网） |
| softpal | `sena_rs` | Rust | MPL-2.0 | ✅ | ✅ |

构建产物：`out/engines/<fw>-ios-arm64.tar.gz`（设备）/ `<fw>-ios-sim-x86_64.tar.gz`（模拟器）。

---

## 2. 构建命令

```bash
# krkr2（C++，走 vcpkg）
bash scripts/build_krkr2_ios.sh aarch64-apple-ios      # 设备
bash scripts/build_krkr2_ios.sh x86_64-apple-ios       # 模拟器
#   ⚠️ 必须固定 LILAS_ENGINE_WORK_DIR（默认 ~/.cache/shinki-krkr2-work），
#      换目录会改 vcpkg install-root 哈希 → 113 个包全量重编（25~40 分钟）

# 四个 Rust 引擎
bash scripts/build_shinki_rust_engine_ios.sh siglus|ethornell|fvp|softpal
LILAS_ENGINE_TARGET=x86_64-apple-ios bash scripts/build_shinki_rust_engine_ios.sh siglus   # 模拟器

# App / IPA
bash scripts/build_ipa_macos.sh simulator   # → ios/build/simulator/...LilaSGal.app
bash scripts/build_ipa_macos.sh device      # → out/LilaSGal-unsigned.ipa
```

---

## 3. 这台 VM 的构建前置（缺一个就编不过）

| 依赖 | 路径 | 为什么 |
|---|---|---|
| pkg-config / cmake / ninja / ccache | `~/tools/bin` | vcpkg 的 `vcpkg_fixup_pkgconfig` 硬找 `pkg-config`；非交互 ssh 的 PATH 里没有它 |
| **Temurin JDK 17** | `~/tools/jdk/Contents/Home` | ethornell 的 `ruffle_core` build.rs 要 javac 生成 playerglobal（`[DSH-PATCH-E4]` 自动接） |
| **CPython 3.12** | `~/tools/py312` | vcpkg 的 `vcpkg-tool-meson` 要求 python ≥ 3.10；系统只有 3.9.6（`[DSH-PATCH-E6]`） |
| **rustup 垫片** | `~/tools/bin/rustup` | `core-ci.py` 会跑 `rustup toolchain install 1.99.1`（要联网）；已装 `1.99.1-x86_64-apple-darwin` 时直接返回 0 |
| 反向代理隧道 | `ssh -R 17897:127.0.0.1:7897` | VM 内 `http_proxy=http://127.0.0.1:17897`；宿主 Clash Verge 必须在跑（`D:\clashvpn\Clash Verge\clash-verge.exe`） |
| Metal Toolchain | `xcodebuild -downloadComponent MetalToolchain` | 组件缺失时 `xcodebuild` 报 `cannot execute tool 'metal'` |

---

## 4. 补丁清单（都在 build 脚本里，可 grep 编号）

| 编号 | 位置 | 作用 |
|---|---|---|
| `[DSH-PATCH-24]` | `build_krkr2_ios.sh` | iOS 图形缓存上限 512MB → 192MB（+ 构建期源码断言） |
| `[DSH-PATCH-25/25b/25c/25d]` | `ShinkiEngineSession.swift` | teardown 失败后卸载常驻 core；`LILAS_NO_EVICT=1` 保留（实验开关） |
| `[DSH-PATCH-26]` | `build_krkr2_ios.sh` | `TVPSystemUninit()` 前跑两轮 `DoGarbageCollection()` |
| `[DSH-PATCH-27]` | 同上 | shutdown 失败时打印 `eTJSScriptError` 的 trace |
| `[DSH-PATCH-28]` | 同上 | `TJS_E_ACCESSDENYED` 抛出点附 `[member=…]` |
| `[DSH-PATCH-29]` | 同上 | `LILAS_SKIP_UNINIT=1` 诊断开关 |
| `[DSH-PATCH-30]` | 同上 | `LILAS_UNINIT_VM_ONLY=1` 只销毁 VM |
| `[DSH-PATCH-31]` | 同上 | `TVPBeginSystemSession()` 清空 `TVPAtExitInfos`（会话级回调重置） |
| `[DSH-PATCH-32]` | 同上 | `TVPInitDirectSound()` 复位 `TVPDirectSoundShutdown`（音频可重入） |
| `[DSH-PATCH-33/34]` | 同上 | `git fetch` / `submodule update` 离线容错 |
| `[DSH-PATCH-E1..E8]` | `build_shinki_rust_engine_ios.sh` | 引擎仓库 `core-ci.py` 的 py3.10→3.9 降级、iOS 交叉白名单、架构感知校验、JDK/python3.12 接入、rustup 容错、离线 fetch、模拟器目标切换 |

---

## 5. 模拟器复现器（krkr2 二次进入问题）

```bash
# 无人值守「进游戏 → 8s → 退出 → 2.5s → 再进」，日志标 [DSH-SIM-LOOP]
SIMCTL_CHILD_LILAS_SIM_AUTO_GAME=星光 \
SIMCTL_CHILD_LILAS_SIM_AUTO_MODAL=1 \
SIMCTL_CHILD_LILAS_SIM_REOPEN_LOOP=1 \
xcrun simctl launch --terminate-running-process booted com.lilasgal.app
# 诊断开关（可叠加）：LILAS_SKIP_UNINIT=1 / LILAS_NO_EVICT=1 / LILAS_UNINIT_VM_ONLY=1
```

**已定位的层次（逐层剥）**

1. 第一次 `stop()` 干净 → 第二次 `open()` 崩在游戏 `system/Initialize.tjs` 写 `System.debugWindowEnabled` 只读 → `[DSH-PATCH-31]` 修掉（at-exit 回调重复执行）
2. 修完后改崩在 `tTJSNI_WaveSoundBuffer::Open → TVPInitDirectSound` → `[DSH-PATCH-32]` 修掉（音频进程级 shutdown 标志）
3. 现在 SEGV 在 `tTVPApplication::Run()`（`TVPMainScene::update → doStartup` 调用链内）；下一步需要在 `Run()` 里加打点或 lldb attach 拿行号

---

## 6. 已知坑

- **`LILAS_ENGINE_WORK_DIR` 不能随便换**：会改变 vcpkg install-root 哈希 → 113 包全量重编。
- **`TVPAddLog` 在 iOS 嵌入式构建里是空宏**：写进 C++ 的标记串不会进二进制，别拿它做门禁；用「构建期 grep 源码」。
- **framework 含 ObjC 类 → `dlclose` 不会真正卸载**（`dlclose_rc=0` 但镜像仍在），所以依赖「卸载重载来重置静态量」的思路不可靠。
- **宿主 Clash Verge 会自己退出**（只剩 `clash-verge-service`），一退所有联网构建全断；构建前先 `nc -z 127.0.0.1 17897`。
- **磁盘**：VM 只有 80 GB，`build/engines/*/cargo-target` 每个 2~3 GB，**编完必须立刻删**；写满后 `git`/vcpkg/rustc 会以各种莫名错误失败（`No space left on device`、`index.lock`、vcpkg 崩溃）。

---

## 7. 引擎自检（不用进游戏）

```bash
SIMCTL_CHILD_LILAS_SIM_ENGINE_SELFTEST=1 \
  xcrun simctl launch --terminate-running-process booted com.lilasgal.app
# 日志里会出 5 条：[DSH-SELFTEST] <engine> dlopen=ok abi=true path=<framework>
```

真机同理（启动参数换成 Xcode scheme 的 Environment Variables）。这条能验证「打包 / 签名 / 嵌入 / ABI 导出」四层，不用准备游戏。
