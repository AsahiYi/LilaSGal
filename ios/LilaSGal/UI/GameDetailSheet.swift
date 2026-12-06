import SwiftUI

struct GameDetailSheet: View {
    @State var game: GameItem
    @ObservedObject var store: GameLibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var showDeleteAlert = false

    var body: some View {
        NavigationStack {
            Form {
                Section("基础信息") {
                    TextField("显示名称", text: $game.title)
                    LabeledContent("识别引擎", value: game.engineName)
                    LabeledContent("识别置信度", value: "\(game.confidence)%")
                    LabeledContent("渲染模式", value: game.renderMode.label)
                    LabeledContent("导入方式", value: game.importMode.badgeText)
                    if !game.entryFile.isEmpty {
                        LabeledContent("入口文件", value: game.entryFile)
                    }
                }

                Section("中文汉化与字体适配") {
                    Picker("文本编码", selection: $game.encoding) {
                        ForEach(TextEncodingOption.allCases) { opt in
                            Text(opt.displayName).tag(opt)
                        }
                    }

                    if game.engineId == "krkr" {
                        Button {
                            store.fixStartupTjs(for: game)
                        } label: {
                            Label(
                                game.needsStartupTjs ? "检测到缺 startup.tjs，一键自动补全" : "检查 / 补全 startup.tjs",
                                systemImage: "wrench.and.screwdriver"
                            )
                        }
                    }
                }

                Section("存档保护") {
                    Button {
                        store.backupSaves(for: game)
                    } label: {
                        Label("备份当前 savedata 存档快照", systemImage: "externaldrive.badge.plus")
                    }
                }

                if !game.signals.isEmpty {
                    Section("Rust 内核识别特征") {
                        ForEach(game.signals, id: \.self) { sig in
                            Text(sig)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    Button(role: .destructive) {
                        showDeleteAlert = true
                    } label: {
                        Label("移除游戏", systemImage: "trash")
                    }
                }
            }
            .navigationTitle("游戏配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        store.updateGame(game)
                        dismiss()
                    }
                }
            }
            .confirmationDialog("确认移除 \(game.title)？", isPresented: $showDeleteAlert, titleVisibility: .visible) {
                Button("仅从列表移除（保留原文件）", role: .destructive) {
                    store.removeGame(game, deleteManagedFiles: false)
                    dismiss()
                }
                if game.importMode == .managedDocuments {
                    Button("彻底删除本地解压文件", role: .destructive) {
                        store.removeGame(game, deleteManagedFiles: true)
                        dismiss()
                    }
                }
                Button("取消", role: .cancel) {}
            }
        }
    }
}
