# LilaSGal 代码检查报告（QK-REVIEW）

> 2026-12-09 · 作者：Claude（标记 `[QK-n]`，changelog 编号 `Q<n>`）
> 范围：项目自有 36 个源码文件。CI 三个 yml、ABI 头后半、LibraryView/SettingsView/GameDetailSheet 中段只部分阅读；上游引擎源码未读，相关结论标「待核实」。
> 原则：结论以代码和实测数据为准，文档（手册/changelog）只作线索。

## 一、总体结论

1. Neon 的骨架（ABI 宿主、Metal、崩溃日志、FFI、构建打包、UI）质量较好，问题多为细节。
2. 苏苏（DSH）的改动集中在运行时与诊断，问题也集中在此：诊断代码改变了程序行为、未核实的结论被写进文档并层层推导、补丁堆积未清理。
3. 二次进入 bug 很可能不在 `debugWindowEnabled` 本身，见第三节。
4. 手册/changelog 中至少 6 条结论已被代码或实测推翻。

## 二、严重问题（P0）

| # | 问题 | 位置 / 作者 | 影响 |
|---|---|---|---|
| 1 | #47 探针无门控，每会话对 `debugWindowEnabled` 写 4 次再 DeleteMember | build_krkr2_ios.sh 3736–3803 / 苏苏 | 诊断改写了出问题的属性；0.2.0 (11) 正式包也带着 |
| 2 | `stop()` 无条件 `evictAll()`，`deinit` 也调用 `stop()` | ShinkiEngineSession.swift 1110–1124、1258 / 苏苏 #25b | 临时 Session 释放会卸掉在用的 core；且 dlclose 实测未卸载镜像（exec2 序号连续），「每局干净 dlopen」不成立 |
| 3 | `@StateObject` 双重初始化（声明默认值 + init 赋值） | PlayerContainerView.swift 234/239 | View 重建时多建 Session，触发问题 2 |
| 4 | dumped/ 诊断文件只追加不清空 | #46/#50/#51 / 苏苏 | 多次运行数据可能混杂 |

## 三、二次进入 bug 重新梳理

### 被推翻的旧结论
- 「会话 2 执行两次 Initialize.tjs，因预处理器守卫残留」：会话 1 执行的是游戏自己的 `system/Initiallze.tjs`（两个 l），从未执行 `system/Initialize.tjs`。
- 「dlclose 后 static 重置」：exec2 序号 #1→#284 连续，`startup.tjs` 出现在 #1 和 #146，同一进程两次会话。
- `objthis` 0x0 与非零之争：是 #46 在 D52 重写了取值方式（`clo.ObjThis` 为空时取 `ra[-1]`），现场未变。
- D16 null 访问结论已过时，但 GameSessionKeeper 注释仍引用。

### 新嫌疑（按可能性，均未验证）
1. 上游启动兜底（ScriptMgnIntf.cpp）：`startup.tjs` 抛异常时，若存在 `system/Initialize.tjs` 则吞掉异常并执行它。会话 2 末尾的两次 Initialize 符合此模式。真正的第一个错误是被吞掉的异常，它只进了 spdlog（不进 App 日志）。
2. `TVPStartupSuccess` 跨会话未复位：补丁脚本中无复位，#31/#36 未覆盖（待上游源码核实）。
3. #47 探针在会话 1 删除了 `debugWindowEnabled`，改变了会话 2 的初始状态。
4. （弱）lilas-core 生成的 startup.tjs stub 也执行 `system/Initialize.tjs`。

验证：一次一个变量。先关 #47，再把 spdlog 接文件 sink，读出 `startup.tjs threw ...` 的原文。

## 四、分模块问题清单

### 引擎层
- 中｜`load()` 复用常驻 core 与 `stop()` 每次卸载互相矛盾（苏苏 #25b）
- 中｜自检 dlopen/dlclose 干扰引用计数（苏苏）
- 低｜Shim 未监听 willEnterForeground（Neon）
- 低｜`sendWheel` 未用 framePixel（Neon）

### 播放器层
- 中｜「退出当前游戏」按钮直接 stop、绕过保活；手势返回走保活，两路径不一致
- 中｜`keepSessionForLater` 仅 `.running` 时保活
- 低｜`adoptKeptSessionIfAvailable` 丢弃 `take()` 返回值
- 低｜主线程同步上传纹理；`buildPipeline` 失败无日志；缩小显示仍用 Catmull-Rom（Neon）

### 服务层
- 高｜ZipExtractor 不支持 ZIP64、整块读入内存、无 CRC、未处理加密条目（Neon）
- 中｜编码规则三处冲突：Rust 对 krkr 推荐 utf8；Swift 失败默认 gbk；makeGameItem 把 sjis 强改 gbk
- 中｜存档目录写死 `savedata`（仅适用 krkr）
- 中｜恢复存档只覆盖不清理、无回滚
- 中｜书签 stale 未处理
- 低｜LaunchDiagnostics.log 每行 fsync
- 低｜CoverMetadataService 注释与顺序不符；UA 版本写死；VNDB sexual 标记未过滤（待决策）

### Rust lilas-core
- 中｜22 个引擎规则仅 2 个测试，Siglus 规则无测试
- 低｜检测错误 JSON 在 Swift 侧被静默吞掉；FFI 其余部分规范（Neon）

### 构建脚本
- 中｜Rust 引擎脚本 E2/E5/E8/E9/E10 嵌在 E1 的 if 内；锚点不匹配只打印 skipping（苏苏）
- 中｜3950/3952 行 `Verified DSH-PATCH-24/26` 无实际检查（苏苏）
- 中｜大量 spdlog 打点可能不进日志（Neon）
- 低｜#42 重复判断且归档未释放；#43 死代码在 tick 热路径；3927 行残缺注释（苏苏）
- 低｜最低系统 App 17.0 / framework 16.0 不一致；framework 版本写死
- 中｜build_ipa_local_vm.ps1 用 `~/LilaSGal_build`（手册为 `~/LilaSGal`），且排除 ios/Vendor，出的 IPA 无引擎（Neon）

### 文档
- 手册中 #48/#49 失败原因、objthis、changelog 编号（D55/D56）、验收文档 P0 目标已过时
- D50–D55 时间戳与正文不符

## 五、分阶段方案（每步需确认）

**阶段 0 止血（不改游戏逻辑）**
1. #47 加环境变量门控（默认关），删除 #43
2. 每次启动清空 dumped/，每行带 pid + 会话号
3. spdlog 统一接文件 sink `Documents/dumped/engine.log`
4. 修假 Verified；Rust 脚本补丁跳过改为报错

**阶段 1 查清二次进入**
5. `REOPEN_LOOP=1` 复现，取得被吞的 startup.tjs 异常原文
6. 上游源码核实 `TVPStartupSuccess` 等静态量，大概率在 `TVPBeginSystemSession()` 补复位
7. 验收：`REOPEN_LOOP=2` 两次 `open() OK`，再考虑撤保活

**阶段 2 会话生命周期重构**
8. core 常驻不卸载，移除 evictAll 无条件调用，deinit 不做 teardown
9. 修 `@StateObject` 双重初始化；两条退出路径统一

**阶段 3 数据与导入（迁入 Rust）**
10. ZIP 解压迁入 Rust（`zip` crate：ZIP64、流式、CRC、拒绝加密）
11. 编码策略统一到 Rust：识别优先、用户设置兜底
12. 存档备份/恢复迁入 Rust：按引擎配置目录、清空后恢复、失败回滚；Swift 侧处理书签 stale

**阶段 4 工程卫生**
13. detector 每引擎至少 1 个测试；统一最低系统与版本号来源；清理回滚残留；手册标注已推翻结论

## 六、语言分层建议

| 层 | 语言 | 内容 |
|---|---|---|
| 外壳/平台 | Swift | UI、Metal、手势、书签与沙盒、生命周期、引擎会话（dlopen + ABI + 保活） |
| 内核 | Rust | 引擎识别、归档/ZIP 解析、编码判断、存档管理、（可选）游戏库数据 |
| 引擎 | 原语言 | krkr2=C++，其余四个=Rust，不重写 |

理由：Rust 的核心价值是安全地解析不可信文件；会话管理本就位于 Swift↔C ABI 之间，再加一层 Rust 只会多一道 FFI 边界。
内核扩大后：JSON 改用 `serde`；接口可考虑 `uniffi` 代替手写 C 头；跨 FFI 日志需统一打通。

## 七、标注约定

- Claude 写的代码：`[QK-n 2026-12-09 · Claude]`
- changelog：新开 `Q1` 起编号，不续 D56
- 一次只改一个变量，先取证再改码
