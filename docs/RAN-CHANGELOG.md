# 小染（ran）开发日志 · AriaS

## 2026-12-16 · AriaS 0.3.0 (30)

- [小染 20261216] 开屏末尾闪烁根治：`LilaSBrandIntroView.swift` 重构为单一 UIKit 容器（backdrop + MTKView + SwiftUI FX Canvas 同属一个 `UIView`），1.94s 冻结时钟后对整个容器做一次 CoreAnimation alpha 淡出（0.42s），淡出完成才移除；删除纯色幕布 / if-else 拆装 / `stageAlpha` uniform。根因判断：此前多次修复都只在改「拆装遮挡方式」，而可见的闪来自结构切换与纯色幕布本身；现改为结构不变、单层透明度淡出。
- [小染 20261216] 合入 `AppIcon.appiconset` 三态图标（Light / Dark / Tinted，1024×1024 RGB 无 Alpha，Contents.json 三态清单）。
- [小染 20261216] 版本升至 0.3.0 (30)。自检：模拟器 Debug 编译通过、Rust `cargo test -p lilas-core` 40 单测 + 1 集成通过、模拟器引擎自检 8/8、设备 IPA 解包校验（0.3.0/30、com.lilasgal.app、arm64、9 框架、图标 Assets.car、ad-hoc 签名）通过。
- [小染 20261216] 产物：`out/AriaS-0.3.0-unsigned.ipa`（212,908,355 B，SHA-256 `d9a0f69936d95cbe4f81abe59f7005815decc79ec3987549d119c0aab03c77fc`）。
### 2026-12-16 · 0.3.0 (31) 真机录屏逐帧分析后的第二版修复

- [小染 20261216] 真机录屏（58.5fps、785 帧）逐帧亮度/tile 差值/相邻帧残差分析：亮色与暗色两次启动的退场淡出均单调平滑，60fps 录屏无异常帧 → 残留闪为 120Hz 单帧或合成层真机独有。
- [小染 20261216] 退场 t=1.94 先换预解码 `_full.png` 静态 UIImageView 快照并隐藏 MTKView + SwiftUI FX，再做 0.42s 纯 UIKit alpha 淡出；`AriaSRootView` 不再移除开屏 overlay（舞台淡出后自身 `isHidden = true`），避免根 ZStack 重算 Liquid Glass / blur 库页。
- [小染 20261216] 0.3.0 (31) 设备 IPA：`out/AriaS-0.3.0-unsigned.ipa`，212,909,974 B，SHA-256 `b61e832217e64316afc1629e730dd2d9a1db151a5387120fe9228ad01087d017`。