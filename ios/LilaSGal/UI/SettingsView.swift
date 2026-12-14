import SwiftUI
import UIKit

struct SettingsView: View {
    @ObservedObject var store: GameLibraryStore
    @AppStorage("lilas.appearanceMode") private var appearanceRaw: String = AppearanceMode.system.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @State private var showDiagnosticsLog = false
    // [Codex 2026-12-14] 原 lilas.player.autoConfirmInfoModal 根据标题猜测操作，改由玩家决定。
    @AppStorage(LaunchDiagnostics.preference) private var debugEnabled = false
    @Environment(\.dismiss) private var dismiss
    private let engines = EngineRegistry.allDescriptors

    private var activeFontInfo: InstalledFontInfo? {
        guard let selected = store.defaultFontFileName else { return nil }
        return store.installedFonts.first { $0.fileName == selected }
    }

    private var previewDialogueFont: Font {
        if let psName = activeFontInfo?.postScriptName {
            return .custom(psName, size: 15)
        }
        return .system(size: 15, weight: .regular, design: .rounded)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackdropView(accentColor: LilaSTheme.lilac)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 20) {
                        appearanceCard
                        floatingCard
                        diagnosticsCard
                        bundledEnginesCard
                        fontWorkshopCard
                        localizationCard
                        gesturesGuideCard
                        aboutCard
                        Spacer().frame(height: 36)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                }
                .lilasSoftScrollEdges()
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .onAppear {
                store.refreshInstalledFonts()
            }
            .sheet(isPresented: $showDiagnosticsLog) {
                LaunchDiagnosticsSheet()
            }
        }
    }

    // [Codex 2026-12-14] 原 miniPhonePreview 和逐行许可证见 af34c51。用系统分段选项，按收藏分组。
    private var appearanceCard: some View {
        settingsCard(title: "外观与色彩") {
            Picker("外观", selection: $appearanceRaw) {
                ForEach(AppearanceMode.allCases) { mode in Text(mode.title).tag(mode.rawValue) }
            }.pickerStyle(.segmented)
        }
    }

    private var floatingCard: some View {
        settingsCard(title: "游戏悬浮球", subtitle: "拖动改变位置，轻点打开菜单。三指轻点也能打开。") {
            FloatingMenuPreferences()
        }
    }

    private var bundledEnginesCard: some View {
        let counts = Dictionary(grouping: store.games.compactMap { EngineRegistry.frameworkName(for: $0.engineId) }, by: { $0 }).mapValues(\.count)
        let others = engines.filter { counts[$0.frameworkName] == nil }
        return settingsCard(title: "游戏引擎", subtitle: "导入时自动匹配，已内置 \(engines.filter(\.isInstalled).count) 种。") {
            VStack(spacing: 14) {
                ForEach(engines.filter { counts[$0.frameworkName] != nil }) { engine in
                    engineRow(engine, count: counts[engine.frameworkName] ?? 0)
                }
                if !others.isEmpty {
                    DisclosureGroup(counts.isEmpty ? "查看全部引擎" : "其他引擎") {
                        ForEach(others) { engine in
                            engineRow(engine, count: 0).padding(.top, 12)
                        }
                    }.font(.subheadline)
                }
            }
        }
    }

    private func engineRow(_ engine: BundledEngineDescriptor, count: Int) -> some View {
        HStack {
            Image(systemName: engine.isInstalled ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(engine.isInstalled ? Color.green : Color.orange)
            Text(engine.displayName)
            Spacer()
            Text(engine.isInstalled ? (count == 0 ? "已内置" : "\(count) 部") : "未安装").foregroundStyle(.secondary)
        }.font(.subheadline)
    }

    // MARK: - 2. Live Chinese Font Workshop (Galgame Dialogue Preview)

    private var fontWorkshopCard: some View {
        // [Codex 2026-12-13] 原行将 Swift 闭合符号注释掉，恢复调用，保留 AriaS 文案。
        // settingsCard(title: "中文字体工坊", subtitle: "将 .ttf / .otf / .ttc 放入「文件 → AriaS → Fonts」即可实时试看" // [Muse 2026-12-13] 原 LilaSGal，改名 AriaS) {
        settingsCard(title: "对话字体", subtitle: "将字体放入「文件 → AriaS → Fonts」。支持自定义字体的游戏会使用此选择。") {
            VStack(alignment: .leading, spacing: 14) {
                // Miniature Visual Novel Dialogue Stage
                ZStack(alignment: .bottomLeading) {
                    LinearGradient(
                        colors: [
                            Color(red: 0.24, green: 0.16, blue: 0.44),
                            Color(red: 0.48, green: 0.24, blue: 0.44),
                            Color(red: 0.12, green: 0.09, blue: 0.20)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    RadialGradient(
                        colors: [LilaSTheme.roseMist.opacity(0.45), .clear],
                        center: UnitPoint(x: 0.85, y: 0.18),
                        startRadius: 8,
                        endRadius: 150
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        Text("LilaS")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .background(LilaSTheme.lilac.opacity(0.85), in: Capsule())

                        Text("「晚风掠过丁香花丛，今晚也一起推完这一章吧。」")
                            .font(previewDialogueFont)
                            .foregroundStyle(.white.opacity(0.95))
                            .lineSpacing(4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(.black.opacity(0.52), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(.white.opacity(0.18), lineWidth: 0.6)
                    }
                    .padding(10)
                }
                .frame(height: 126)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                // Font Selector Pills
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        fontPill(title: "系统默认", fileName: nil)
                        ForEach(store.installedFonts) { font in
                            fontPill(title: font.displayName, fileName: font.fileName)
                        }
                        Button {
                            LilaSHaptics.light()
                            store.refreshInstalledFonts()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .semibold))
                                .padding(8)
                                .background(LilaSTheme.cardFill(for: colorScheme), in: Circle())
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func fontPill(title: String, fileName: String?) -> some View {
        let isSelected = (store.defaultFontFileName == fileName)
        return Button {
            LilaSHaptics.selection()
            withAnimation(LilaSMotion.snappy) {
                store.setDefaultFont(fileName)
            }
        } label: {
            Text(title)
                .font(.system(size: 12, weight: isSelected ? .semibold : .medium, design: .rounded))
                .foregroundStyle(isSelected ? .white : .primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    isSelected ? LilaSTheme.lilac : LilaSTheme.cardFill(for: colorScheme),
                    in: Capsule()
                )
        }
        .buttonStyle(ScalePressButtonStyle(pressedScale: 0.94))
    }

    // MARK: - 3. Default Localization Encoding

    private var localizationCard: some View {
        settingsCard(title: "文字编码") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("新导入游戏默认编码")
                        .font(.subheadline.weight(.medium))
                    Text("硬盘版汉化优先选 GBK，日文原版选 Shift-JIS")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("默认编码", selection: $store.defaultEncoding) {
                    ForEach(TextEncodingOption.allCases) { opt in
                        Text(opt.displayName).tag(opt)
                    }
                }
                .labelsHidden()
            }
        }
    }

    // MARK: - 4. Visual Gesture Guide Grid

    private var gesturesGuideCard: some View {
        settingsCard(title: "手势指南") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                gestureTile(icon: "hand.tap.fill", title: "单指轻点", desc: "推进剧情 / 左键")
                gestureTile(icon: "hand.point.up.left.fill", title: "双指轻点", desc: "呼出游戏右键菜单")
                gestureTile(icon: "arrow.up.and.down", title: "双指上下滑", desc: "滚轮 / 查看历史记录")
                // [Codex 2026-12-13] 原行将 Swift 闭合符号注释掉，恢复调用，保留 AriaS 文案。
                // gestureTile(icon: "ellipsis.circle.fill", title: "三指轻点", desc: "呼出 AriaS 面板" // [Muse 2026-12-13] 原 LilaSGal，改名 AriaS)
                gestureTile(icon: "ellipsis.circle.fill", title: "三指轻点", desc: "呼出 AriaS 面板")
            }
        }
    }

    private func gestureTile(icon: String, title: String, desc: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(LilaSTheme.lilac)
            Text(title)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
            Text(desc)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.035),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }

    // [Codex 2026-12-14] 原常驻诊断、核心架构与 gameplayCard 见 af34c51。日志仅在主动开启时显示。
    private var diagnosticsCard: some View {
        settingsCard(title: "问题排查") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Debug 调试模式", isOn: $debugEnabled).accessibilityIdentifier("settings.debug")
                    .onChange(of: debugEnabled) { _, enabled in LaunchDiagnostics.setEnabled(enabled) }
                if debugEnabled {
                    Text("日志保存在本机，可能包含游戏名和文件路径。分享前请检查内容。关闭后保留已有记录。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button { showDiagnosticsLog = true } label: {
                        Label("查看与导出日志", systemImage: "doc.text.magnifyingglass")
                    }.accessibilityIdentifier("settings.logs")
                }
            }
        }
    }

    private var aboutCard: some View {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return settingsCard(title: "关于") {
            VStack(spacing: 12) {
                LabeledContent("AriaS by LilaS", value: "\(version) (\(build))")
                DisclosureGroup("引擎开源许可") {
                    ForEach(engines) { engine in
                        LabeledContent(engine.displayName, value: engine.licenseSummary).font(.caption).padding(.top, 8)
                    }
                }
            }.font(.subheadline)
        }
    }

    private func settingsCard<Content: View>(
        title: String,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)

            content()
                .padding(16)
                // [Codex 2026-12-14] 原 cardFill + hairline，随系统切换原生玻璃和材质回退。
                .frame(maxWidth: .infinity, alignment: .leading)
                .lilasGlassCard(cornerRadius: 24)
        }
    }
}

struct LaunchDiagnosticsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var logText: String = "正在读取诊断日志…"
    @State private var copiedHint: Bool = false

    private func reloadLogAsync() {
        Task.detached(priority: .userInitiated) {
            let content = LaunchDiagnostics.readLastLaunchLog()
            await MainActor.run {
                logText = content
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(logText)
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            .navigationTitle("启动诊断日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ShareLink(item: LaunchDiagnostics.lastLaunchLogURL) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    Button {
                        reloadLogAsync()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    Button(copiedHint ? "已复制" : "复制") {
                        UIPasteboard.general.string = logText
                        LilaSHaptics.light()
                        copiedHint = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                            copiedHint = false
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
            .task {
                // [Muse 2026-12-11] 0.2.7: live-refresh while the sheet is
                // open so engine lines emitted after opening (ONS periodic
                // audio stats, late startup lines) appear without reopening.
                reloadLogAsync()
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled { break }
                    reloadLogAsync()
                }
            }
        }
    }
}
