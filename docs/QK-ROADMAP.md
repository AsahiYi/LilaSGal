# LilaSGal 项目计划书（QK-ROADMAP）

> 2026-12-09 · 作者：Claude（[QK]）· 配套：docs/QK-REVIEW.md（问题清单）
> 标注规则：✅实测 / 📄仅文档记载未核实 / ❓未知。凡 📄 项在动手前必须先核实。

---

## 0. 目标与不做的事

**目标**：iOS 上的通用 galgame 启动器。把开源引擎实现编成 framework，用统一 ABI（Shinki ABI v3）加载，用户导入自己合法持有的游戏后直接游玩。

**完全适配的定义**：ENGINE-ACCEPTANCE.md 的 8 项（A1 启动 / A2 二次进入 / A3 存档 / A4 菜单 / A5 视频 / A6 字体 / A7 分辨率 / A8 崩溃恢复）全部有截图或日志证据。

**不做**：游戏分发、汉化与翻译、破解与 DRM 绕过、Android/桌面端、重写上游引擎。

**红线**：
1. 默认零 GPL/AGPL 代码进入 App 二进制（manifest policy.zero_gpl）。**唯一有记录的例外是 ONS 引擎**（ONScripter 系，GPL-2.0-or-later，2026-12-09 决定），必须同时满足以下三个条件：
   - ONS 做成独立的 framework（LilaONS.framework），不和其他引擎或 App 主体共享 GPL 代码。出事时只拿掉这一个模块。
   - ONS 部分的源码和我们的修改完整公开，仓库地址写进 App 的「关于」页。
   - IPA 里带上 GPL-2.0 全文，以及 Ogapee、jh10001、YuriSizuku 的版权声明。
   - 风险：被版权方投诉时，处理方式是下架或移除 ONS 模块。除 ONS 外禁止引入任何新的 GPL 依赖，其他引擎继续保持零 GPL。
2. GPL 源码（Aether、xsystem4、xsystem35-sdl2）及其反编译产物（research/re/gdre_out）只能阅读理解，不复制、不翻译成我们的代码。
3. MPL-2.0 引擎改动了的文件要公开修改记录（MODIFICATIONS.md + 补丁仓库）。

---

## 1. 架构终态

```
Swift 外壳        UI · Metal 渲染 · 手势 · 书签/沙盒 · 生命周期 · 引擎会话(dlopen + ABI v3)
   │ C ABI（lilas_core.h，后期可改 uniffi）
Rust 内核 lilas-core   引擎识别 · ZIP/归档解析 · 编码判断 · 存档管理 · 游戏库数据 · 统一日志
   │
引擎 framework（各用上游原语言，各自 dlopen）
   krkr2(C++) · siglus_rs · ethornell_rs · rfvp · sena_rs · 后续新增…
```

**会话模型（阶段 2 落地）**
- framework 加载后常驻，不再 dlclose（实测卸载不掉，假装卸载只会制造混乱）。
- 引擎必须支持同进程多次 open/close。做不到的引擎在 manifest 里标 `reentrant:false`，宿主强制走保活或提示重启 App。
- 一个 Session 对象对应一次 open；deinit 里不做 teardown，退出路径只有一个函数。

**可观测性（阶段 0 落地）**
- 所有引擎日志（spdlog / Rust log / 宿主）统一汇到 `Documents/Logs/session-<pid>-<n>.log`，每行带会话号。
- 诊断探针必须用环境变量开启，默认关闭，并且只读不写游戏状态。

---

## 2. 里程碑

每个阶段结束都要：模拟器跑通、真机抽测、changelog 记一条 Q<n>、提交说明用 [qk] 开头。

### M0 止血与可观测（约 0.5–1 天）
| 交付 | 验收 |
|---|---|
| #47 加门控、删 #43 | 不设环境变量时 dumped/ 下不出现 dbgwin.txt |
| 启动时清空 dumped/，每行带 pid 和会话号 | 两次启动的文件互不混杂 |
| spdlog 接文件 sink | 能看到 `SHINKI_EMU_KRKR_DBG startup.tjs threw ...` |
| 修掉假 Verified；Rust 脚本补丁跳过时报错 | 故意弄坏一个锚点，构建会失败 |
| VM 仓库同步（先备份 10 个未提交文件，再统一到 ~/LilaSGal） | VM 与宿主 HEAD 一致 |

### M1 krkr2 二次进入（约 1–3 天）
| 交付 | 验收 |
|---|---|
| 拿到被吞掉的 startup.tjs 异常原文 | 日志里有完整报错和 trace |
| 核实 TVPStartupSuccess 等会话级静态量，在 TVPBeginSystemSession 里复位 | `REOPEN_LOOP=2` 两次都 open() OK |
| A2 转为 ✅，保活降级为可选优化 | 验收表更新并附日志 |

### M2 会话生命周期重构（约 1–2 天）
- 去掉 evictAll 的无条件调用，core 常驻；修 @StateObject 双重初始化；两条退出路径合并。
- 验收：五个引擎连续进出各 5 次不崩，内存曲线不持续上涨。

### M3 krkr2 补满 8 项（约 3–5 天）
- A3 存档：确认 krkr2 存档写在哪里（游戏目录还是沙盒），备份/恢复按引擎配置。
- A4 菜单、A5 视频（KRMoviePlayer 直出路径）、A6 字体（CJK 与自定义字体）、A7 分辨率（iPad / 非 16:9）、A8 强杀后重进。
- 准备 2–3 款不同年代的 krkr 游戏做回归（KAG3 老游戏、krkrz 新游戏、CafeStella）。

### M4 Rust 内核扩容（约 3–5 天）
- ZIP：`zip` crate，支持 ZIP64、流式解压、CRC 校验、拒绝加密条目，处理 GBK/SJIS 文件名。
- 编码：统一由 Rust 判断（识别结果 > 用户设置 > 默认 auto），删掉 Swift 侧两处冲突规则。
- 存档：按引擎配置存档目录；恢复前先快照，失败回滚。
- detector：每个引擎至少一个正例、一个反例测试，JSON 改用 serde。
- 验收：`cargo test` 全绿，导入一个 >4 GB 的 ZIP 成功且内存峰值 <300 MB。

### M5 其余四个已接入引擎补测（约 1–2 周，看能找到哪些游戏）
- siglus 真游戏、RealLive/AVG32/UK2、ethornell、rfvp、sena 各至少 1 款真游戏，逐项填 8 项表。
- 每个引擎遇到的问题按第 4 节流程处理，补丁做成独立 .patch 文件。

### M6 构建工程化（约 2–3 天，可与 M5 并行）
- 补丁从 shell heredoc 迁成 `patches/<engine>/NNNN-*.patch`，统一用 `git apply --check` 校验。
- VM 环境固化：工具链版本清单 + 一键自检脚本（代理、Metal、磁盘、Python、JDK）+ VM 快照。
- 版本号单一来源（project.yml 生成 framework 的 Info.plist），最低系统统一为 17.0。
- CI 与本地脚本用同一份入口，修掉 build_ipa_local_vm.ps1 排除 Vendor 的问题。

### M7 新引擎扩展（持续进行，按第 3 节优先级）

### M8 发版与稳定性
- 发版前必跑：五引擎自检 + 每个引擎各 1 款游戏的 A1/A2 冒烟 + IPA 体积与 sha256 记录。
- 崩溃日志一键导出；设置页加「引擎日志级别」。

---

## 3. 引擎全表

### 3.1 已接入（framework 已在 IPA 中）
| 引擎 | 上游 | 语言 | 许可证 | 现状 | 下一步 |
|---|---|---|---|---|---|
| KiriKiri2/Z | Project-Shinkirou/krkr2 | C++ | MIT/Apache + KiriKiri2 ✅ | A1 ✅ A2 ❌ | M1/M3 |
| Siglus | siglus_rs | Rust | MPL-2.0 ✅ | 合成工程 ✅ | M5 真游戏 |
| RealLive/AVG32/UK2 | siglus_rs | Rust | MPL-2.0 ✅ | 未测 | M5（成本最低） |
| BGI/Ethornell | ethornell-rs | Rust | MPL-2.0 ✅ | 仅 ABI | M5 |
| FVP | rfvp | Rust | MPL-2.0 ✅ | 仅 ABI | M5 |
| SoftPAL | softpal-rs（sena_rs） | Rust | MPL-2.0 ✅ | 仅 ABI | M5 |
| TyranoScript | WKWebView | — | MIT 📄 | 有容器，未测 | M5 顺带测 |

### 3.2 候选（已能识别，未接入）
优先级 = 用户量 × 有合规实现 × iOS 移植难度。

| 优先 | 引擎 | 候选实现 | 许可证 | iOS 难度 | 备注 |
|---|---|---|---|---|---|
| P1 | Flash (.swf) | ruffle | MIT/Apache ✅ | 中（wgpu，ethornell 已依赖 ruffle_core） | 依赖链已经在构建里了 |
| P1 | CMVS/CVNS | shinki-emu-cmvs | MIT/Apache 📄 | 中 | 走 ShinkiEMU 生态，ABI 一致 |
| P1 | Musica | shinki-emu-musica | MIT/Apache 📄 | 中 | 同上 |
| P1 | Artemis | art3m1s（galplay_refs 有副本） | MPL-2.0 📄 | 中 | 先核实许可证 |
| P2 | MAGES./5pb. | CommitteeOfZero/impacto | ISC 📄 | 高（C++，体量大） | |
| P2 | N2System | nitrosharp / CrySirror | MIT / MPL 📄 | 高（nitrosharp 是 C#，不能直接用） | 优先评估 CrySirror |
| P2 | Leaf/WA2 | shinki-leaf；wa2port 参考 | MIT 📄 | 中 | |
| P2 | CatSystem2 | CrySirror；FelineSystem2 参考 | MPL 📄 / ❓ | 中 | |
| P1 | ONS/NScripter | ONScripter 系（参考 OnscripterYuri），作为零 GPL 红线的有记录例外（见第 1 节第 1 条） | ONScripter/-Jh/-Yuri 均为 **GPL-2.0-or-later ✅**（2026-12-09 已核实） | 低–中 | 不申请授权，直接使用（和 Aether 的做法一样）。必须做成独立 framework、公开源码和修改、包里带上 GPL 文本和版权声明。被投诉时下架或移除该模块 |
| P2 | Majiro / QLIE / AdvHD / ExHIBIT | CrySirror | MPL 📄 | 中 | 一个框架覆盖多家，性价比高 |
| P3 | Ren'Py | 官方 Ren'Py（MIT）+ iOS Python | MIT 📄 | 高（要嵌 Python，包体大） | Aether 有实现，但 GPL，只能参考思路 |
| P3 | System4 / System3.x | xsystem4 / xsystem35 | **GPL-2.0 ✅** | — | **不能用**。除非有非 GPL 实现，否则不支持 |
| P3 | Lucifen / ADV32 / YU-RIS / 其他 | ❓ | ❓ | ❓ | 先查有没有开源实现 |
| 参考 | mkxp（RGSS/RPG Maker） | mkxp | ❓ | — | 不在 galgame 主线，暂不做 |

**说明**：上表 📄 的仓库名和许可证来自 engines/README.md（Neon 的台账），我没有核实仓库是否存在、是否已支持 iOS。M7 每接一个引擎，第一步都是核实这三件事。

### 3.3 GPL 参考资料的使用规则
- 可以：读 Aether 的文档和 doc/game_detection_parity.md 了解游戏目录特征，用来补 detector 规则（只取事实，不抄代码）。
- 不可以：复制或改写 Aether / xsystem 的代码、GDScript、补丁；不在 LilaSGal 仓库存放这些源码。
- 已完成（2026-12-09）：research/ 已移到 `E:\Antigravity\research\`，不在 LilaSGal 仓库内。核实过它从未进入 git 历史（0 个文件）。

---

## 4. 接入新引擎的标准流程

1. **核实**：仓库存在、提交可固定、LICENSE 原文在白名单内、所有依赖递归检查过许可证（cargo-deny / 人工）。
2. **登记**：在 engines/manifest.json 加条目（repo、commit、license、framework_name、reentrant、save_dir 规则）。
3. **适配**：确认实现了 Shinki ABI v3（有 shinki_emu_query 导出）。没有的话，先写最薄的适配层，放在上游 fork 里，不放进我们的 shell 脚本。
4. **构建**：模拟器版 + 真机版，补丁全部是 .patch 文件，构建后用 nm 校验导出符号。
5. **识别**：detector 加规则和测试（正例 + 容易混淆的反例）。
6. **验收**：用 1 款真游戏填 8 项表，没有证据的项一律写「未验证」。
7. **记录**：changelog Q<n>、MODIFICATIONS.md、手册的引擎矩阵。

---

## 5. 测试体系

| 层 | 内容 | 何时跑 |
|---|---|---|
| Rust 单元测试 | detector、ZIP、编码、存档 | 每次提交 |
| Swift 单元测试 | 会话状态机、坐标映射、编码 UI | 每次提交（M2 起补） |
| 模拟器自动化 | 五引擎自检 + 每个引擎 AUTO_GAME + REOPEN_LOOP=2 | 每次出包 |
| 真机冒烟 | A1/A2/A3 | 每次发版 |
| 游戏回归库 | 每个引擎 1–3 款，记录在 docs/TEST-GAMES.md（只记名字和版本，游戏本身不进仓库） | 每次发版 |

---

## 6. 风险

| 风险 | 影响 | 对策 |
|---|---|---|
| krkr2 同进程重入根本做不到 | A2 只能靠保活 | M1 设时间上限（3 天），超时就把保活做成正式方案 |
| 上游仓库停更或删库 | 无法构建 | 每个引擎 fork 到自己的组织，镜像固定的提交 |
| App Store 审核（指南 2.5.2 / 4.7） | 被拒 | 已定上架。framework 随 IPA 打包签名后可以 dlopen；禁止下载可执行代码；App 内不内置、不引导下载任何游戏；先发 TestFlight 再提交审核 |
| 包体过大（目前 88 MB，加 Ren'Py 后会大很多） | 下载慢，审核会关注 | 所有引擎必须打进包里（不能按需下载）；控制方法：strip、LTO、共享依赖去重、资源压缩 |
| VM 只有 80 GB、代理经常断 | 构建频繁失败 | M6 固化环境 + 构建前自检 |
| 许可证误判 | 法律风险 | 每个引擎第一步核实许可证，台账里注明核实日期 |

---

## 7. 需要你决定的事

1. 只做侧载，还是将来要上架 App Store？（这决定了 dlopen 架构能不能保留）
2. research/ 是否移出仓库目录？
3. M7 的引擎顺序：按上表 P1 来，还是你有特别想玩的游戏要优先？
4. VNDB 的 sexual 标记封面要不要过滤或打码？
5. 测试游戏从哪里来：你手上有哪些引擎的游戏？

---

## 8. 近期排期（建议）

| 周 | 内容 |
|---|---|
| 第 1 周 | M0 → M1 → M2 |
| 第 2 周 | M3（krkr2 8 项）+ M6 开始 |
| 第 3 周 | M4（Rust 内核）+ M5 开始 |
| 第 4 周起 | M5 收尾，M7 第一个新引擎（建议 Flash 或 CMVS） |

排期按单人、VM 稳定估算；VM/代理出问题时整体顺延。
