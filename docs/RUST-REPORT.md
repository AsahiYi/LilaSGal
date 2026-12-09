# Rust 在本项目中的定位评估（见解与建议）

> 日期：2026-12-09 · 作者：DSH（苏苏）· 范围：`E:\Antigravity\LilaSGal` 及其上游引擎
> 结论先行：**Rust 用在引擎/解析器/FFI 层是对的；它不是项目的主要成本来源，构建工程化才是。不建议重写任何现有代码。**

---

## 1. 事实：项目现在用什么语言

### 1.1 本仓库自有代码（实测，排除 `research/`、`build/`、`out/`、`.git/`）

| 语言 | 文件数 | 行数 | 职责 |
|---|---:|---:|---|
| Swift | 18 | 7,454 | iOS App：UI、播放器容器、引擎会话、保活、模拟器钩子 |
| Shell | 4 | 4,512 | 构建脚本与**全部引擎补丁**（krkr2 `#24`~`#46`、rust 引擎 `E1`~`E10`） |
| Rust | 6 | 936 | `rust/lilas-core`：引擎识别、清单、文件管理 |
| C/C++ 头 | 3 | 1,005 | Shinki ABI 调用侧的桥接头 |
| Markdown / YAML / JSON / TOML / Python | 17 | 2,034 | 文档、CI、构建辅助 |

### 1.2 仓库之外（VM 上的引擎源码）

| 组件 | 语言 | 说明 |
|---|---|---|
| krkr2 | **C++** | 上游十几年历史的 KAG/吉里吉里生态，体量远大于本项目自有代码 |
| siglus_rs / ethornell_rs / rfvp / sena_rs | **Rust** | 上游移植版（xmoezzz 组织，与 krkr2 同源维护） |

### 1.3 一句话

**App 层 Swift，引擎层「C++ 一个 + Rust 四个」，构建与补丁 Shell，自研核心库 Rust（仅 936 行）。**
「我们主动选择 Rust」的部分只有这 936 行，其余 Rust 全部来自上游引擎。

---

## 2. Rust 在本项目的实际价值（有证据）

| 价值点 | 本项目证据 |
|---|---|
| **解析不可信数据更安全** | XP3 归档、TJS 字节码、Siglus `.pck` 都是外部输入；这一夜 C++ 侧出过 SIGSEGV、悬垂静态量、重复 at-exit 回调，Rust 侧**零内存安全类故障** |
| **FFI 边界干净** | `cdylib` → `.framework` → `dlopen`，Shinki ABI v3 一次接通；五引擎自检 `dlopen=ok abi=true` 全绿 |
| **无 GC 停顿** | 引擎跑 60fps 渲染循环，所有权模型天然无 GC 抖动 |
| **交叉编译省事** | `aarch64-apple-ios` / `x86_64-apple-ios` 一条命令出产物，无需手搓 Xcode 工程 |
| **生态现成** | 四个引擎的 Rust 上游已把 Siglus/BGI/FVP/SoftPAL 的 VM 与渲染搬完，直接用 |

---

## 3. Rust 的代价（同样是本项目实测，不是理论）

| 代价 | 现场记录 |
|---|---|
| **构建链前置依赖爆炸** | krkr2 的 Rust 适配层用 `build.rs` 编 C++，于是要求：vcpkg + cmake + ninja + **Python ≥ 3.10**（本项目装 3.12）+ **JDK 17**（ethornell 的 ruffle 需要 javac）+ Metal Toolchain + rustup 垫片。缺一项就失败，且报错位置与真因相距很远 |
| **磁盘与时间** | 每个引擎 `cargo-target` 2~3 GB；整夜因磁盘满挂了三次（伪装成 git `index.lock` 损坏、vcpkg crash、rustc rmeta 失败） |
| **混合栈调试贵** | 日志管线在 C++ 侧；Rust/C++ 两个 TU 的 `spdlog` 输出进不了 App 的 `last_launch.log`，直接导致 D43/D44 误判「tick 没被调用」（实际 tick 一直在跑，D46 用文件探针才证伪） |
| **平台细节坑** | iOS 模拟器 Metal 的 `max_inter_stage_shader_variables` 只给 15，wgpu 默认 limits 要 16 → 建设备直接失败，靠 `[DSH-PATCH-E10]` 改成 `adapter.limits()` 才通 |
| **编译慢** | 单引擎全量 6~10 分钟；Swift 侧 1 分钟。改一行等十分钟，迭代节奏受影响 |
| **FFI 边界纪律要求高** | panic 跨 FFI 是 UB，必须在每个导出点 `catch_unwind`；`dlclose` 对含 ObjC 类的 framework 不真正卸载，静态量残留（这条与语言无关，但会误导「重载即重置」的假设） |

---

## 4. 横向对比（不迎合）

| 方案 | 优点 | 缺点 | 判断 |
|---|---|---|---|
| **Swift + Rust 引擎 + C++ krkr2（现状）** | 每层用最合适语言；不重写上游；FFI 干净 | 四语言并存；构建链复杂；跨语言调试贵 | **最合理**。瓶颈在构建工程化，不在语言 |
| 全 Swift | 单一语言、迭代最快 | 引擎无法跨平台复用；解析器需重写；ARC 在渲染热路径需谨慎 | 只适合纯 UI 项目 |
| 全 C++ | krkr2 现成、性能上限高 | 内存安全靠自律；新代码风险高；跨平台构建更痛 | 不建议用于新代码 |
| **全 Rust（含重写 krkr2）** | 语言统一、安全性最好 | 十几万行 C++ 重写 + KAG 脚本生态整体搬迁 | **明确不建议**，性价比极低 |
| Flutter / Dart、MAUI | UI 开发快 | 引擎仍需 Rust/C++，多一层 FFI；iOS 体积与启动吃亏 | 不解决核心问题 |

---

## 5. 建议（按优先级）

1. **保持分层，不动语言选择。** UI 继续 Swift，引擎继续「上游什么语言就是什么语言」。不要因为「说好了用 Rust」去重写任何现有代码。
2. **把投入转向构建工程化。** 这一夜 90% 的痛苦来自构建：把 vcpkg / JDK / Python / Metal Toolchain 固化成镜像或 VM 快照；补丁从「shell 里塞 heredoc」改成「独立 `.patch` 文件 + `git apply --check` 校验」。收益是「一晚上挂三次」变成「一次过」。
3. **收缩过度设计。** `lilas-core` 的 936 行只是目录扫描 + 规则匹配，Swift 或 Python 都能做；若目标是单人快速迭代，可以并进 Swift，少一层 FFI、少一份构建产物。这是本项目唯一一处「为同栈而选 Rust」的过度设计。
4. **给 Rust 侧立三条硬规矩**（已在 Rust skill 规则集里）：
   - 所有 `extern "C"` 导出点必须 `catch_unwind`，panic 不得穿越 FFI
   - 解析外部数据用 `Result`，禁止 `unwrap()`（本次 XP3/TJS 解析全程 `Result`，无 panic）
   - 依赖变更后跑 `cargo clippy --all-targets -- -D warnings` 与 `cargo fmt --check`
5. **不要指望 Rust 解决架构问题。** `dlclose` 不卸载、VM 单例、跨会话静态量残留，这些是 C++ 引擎与宿主架构问题，换语言不解决——krkr2 二次进入的根因排查走了 20 多轮就是这个原因。

---

## 6. 如果重来一次

- UI 仍用 Swift。
- 引擎仍「上游什么就用什么」，krkr2 保持 C++。
- `lilas-core` 直接写进 Swift，省掉一层 FFI。
- 第一天就把构建环境固化成镜像，而不是边踩边补。

**总结论**：Rust 在本项目「用对了地方，但份额被高估」。它该待在引擎与解析层；项目的真实瓶颈是构建链与混合栈可观测性，不是语言本身。
