# LilaCMVS.framework

[Codex 2026-12-14] AriaS 0.2.12 使用 manifest 固定的 cmvs-rs 版本。通过 Shinki ABI v3 加载，每次打开创建独立的 Apple 播放器，采用 CPU RGBA8 帧和原生 iOS 音频。保存与读取使用游戏菜单，存档备注沿用默认值。

## 构建与验证

在 Mac 上准备 Xcode、Rust 对应 iOS target、jq 和 XcodeGen。以下命令从项目根目录执行。原有六个框架按原流程准备。

```sh
bash scripts/build_cmvs_ios.sh simulator
bash scripts/build_ipa_macos.sh simulator
# 先安装模拟器 app 并导入本地测试游戏，再运行收藏、退出与回竖测试。
CMVS_SMOKE=1 bash ios/Smoke/run.sh
bash scripts/build_cmvs_ios.sh device
bash scripts/build_ipa_macos.sh device
```

可用 `CMVS_SOURCE` 指定含固定提交的本地 Git 仓库，用 `CMVS_TARGET` 指定 Cargo 编译缓存。脚本只修改临时 git archive 导出树，导出符号仅有 `shinki_emu_query`。框架内附 cmvs-rs 的 MIT、Apache-2.0 和依赖声明，以及校验过的 Noto Sans CJK SC 2.004 和 OFL。启用模拟器的 `LILAS_SIM_ENGINE_SELFTEST=1` 可检查每个框架对 ABI v3 的响应。

## 《天津罪》整合版

- 导入完整游戏根目录，保留 `amatsutsumi.ico`、配置文件、`data/pack`、`Pk` 和 `Scriptspk.UPD` 等。只复制入口脚本会缺资源。自动识别由脚本与归档文件头决定，识别分数不保证所有补丁兼容。
- 检测到 `Pk/Scripts.pk` 时，转换器只接受已知哈希的文件组合。v1.03 继续挂载原版 update.cpz。保留更新版 intcode，其他四份重复脚本成对使用汉化版代码和文本。优先使用 Pk 内带字幕的 CMV 和同文件音轨。
- 首次启动需要额外的临时空间。转换成功后仅在 `Library/Caches/AriaS/CMVS/<UUID>` 发布 116 个文件，约 556 MiB。系统清缓存后会重建。存档、设置独立放在 `Library/Application Support/AriaS/CMVS/<UUID>`，保留原游戏条目的 UUID 才能沿用。
- 测试资源、缓存、存档和截图禁止入库。版本实测和未验收范围见根目录 LilaSGalmemory.md §15.25 起。
