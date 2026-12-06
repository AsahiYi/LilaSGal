import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: GameLibraryStore

    var body: some View {
        NavigationStack {
            List {
                Section("中文汉化默认配置") {
                    Picker("新导入游戏默认编码", selection: $store.defaultEncoding) {
                        ForEach(TextEncodingOption.allCases) { opt in
                            Text(opt.displayName).tag(opt)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("自定义中文字体目录")
                            .font(.subheadline)
                        Text("可通过系统「文件 → 我的 iPhone → LilaSGal → Fonts」放入 .ttf / .otf / .ttc 字体文件。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }

                Section("极简全屏手势") {
                    LabeledContent("单指轻点", value: "左键点击 / 推进剧情")
                    LabeledContent("双指轻点", value: "右键菜单")
                    LabeledContent("双指上下滑", value: "滚轮 / 查看历史记录")
                    LabeledContent("三指轻点", value: "呼出启动器控制面板")
                }

                Section("核心架构与状态") {
                    LabeledContent("Rust 内核版本", value: LilaSCoreBridge.versionString)
                    LabeledContent("C ABI 版本", value: "v\(LilaSCoreBridge.abiVersion)")
                    LabeledContent("渲染管线", value: "SwiftUI + Metal 三模宿主")
                    LabeledContent("JIT 需求", value: "零 JIT（通用自签 / 商店兼容）")
                }

                Section("合规声明") {
                    Text("LilaSGal 外壳与 Rust 核心底座均为 100% 干净自研（Clean-room），不含任何 GPL / AGPL 代码。后续接入的嵌入式引擎框架严格限定 MIT / Apache-2.0 / BSD / ISC / MPL-2.0 合规开源实现。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
        }
    }
}
