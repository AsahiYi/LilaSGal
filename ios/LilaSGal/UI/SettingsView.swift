import SwiftUI
import UIKit

struct SettingsView: View {
    @ObservedObject var store: GameLibraryStore
    @AppStorage("lilas.appearanceMode") private var appearanceRaw: String = AppearanceMode.system.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @State private var showDiagnosticsLog = false
    // [DSH-AUTO-MODAL 20261208] 自动确认「提示类」游戏弹窗
    @AppStorage("lilas.player.autoConfirmInfoModal") private var autoConfirmInfoModal = false

    private var appearanceMode: AppearanceMode {
        AppearanceMode(rawValue: appearanceRaw) ?? .system
    }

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
                        gameplayCard
                        bundledEnginesCard
                        fontWorkshopCard
                        localizationCard
                        gesturesGuideCard
                        diagnosticsCard
                        coreArchitectureCard
                        Spacer().frame(height: 36)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                }
                .lilasSoftScrollEdges()
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.large)
            .onAppear {
                store.refreshInstalledFonts()
            }
            .sheet(isPresented: $showDiagnosticsLog) {
                LaunchDiagnosticsSheet()
            }
        }
    }

    // MARK: - 1. Visual Appearance Switcher (System / Light / Dark)

    private var appearanceCard: some View {
        settingsCard(title: "外观与色彩", subtitle: "浅色通透水晶 / 黑色影院沉浸，实时生效") {
            HStack(spacing: 12) {
                ForEach(AppearanceMode.allCases) { mode in
                    let isSelected = (appearanceMode == mode)
                    Button {
                        LilaSHaptics.selection()
                        withAnimation(LilaSMotion.snappy) {
                            appearanceRaw = mode.rawValue
                        }
                    } label: {
                        VStack(spacing: 9) {
                            miniPhonePreview(for: mode)
                                .frame(height: 78)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(
                                            isSelected ? LilaSTheme.lilac : LilaSTheme.hairline(for: colorScheme),
                                            lineWidth: isSelected ? 2.2 : 0.8
                                        )
                                }
                                .shadow(
                                    color: isSelected ? LilaSTheme.lilac.opacity(0.32) : .clear,
                                    radius: 10,
                                    x: 0,
                                    y: 4
                                )

                            HStack(spacing: 4) {
                                Image(systemName: mode.iconName)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(mode.title)
                                    .font(.system(size: 12, weight: isSelected ? .bold : .medium, design: .rounded))
                            }
                            .foregroundStyle(isSelected ? LilaSTheme.lilac : .secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(ScalePressButtonStyle(pressedScale: 0.95))
                }
            }
        }
    }

    private func miniPhonePreview(for mode: AppearanceMode) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return ZStack {
            switch mode {
            case .light:
                Color(red: 0.96, green: 0.95, blue: 0.98)
                VStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LinearGradient(colors: [LilaSTheme.lilac.opacity(0.65), LilaSTheme.roseMist.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(height: 28)
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.08))
                        RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.08))
                    }
                }
                .padding(8)

            case .dark:
                Color(red: 0.06, green: 0.06, blue: 0.09)
                VStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LinearGradient(colors: [LilaSTheme.lilac.opacity(0.75), Color.indigo.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(height: 28)
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.14))
                        RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.14))
                    }
                }
                .padding(8)

            case .system:
                HStack(spacing: 0) {
                    Color(red: 0.96, green: 0.95, blue: 0.98)
                    Color(red: 0.06, green: 0.06, blue: 0.09)
                }
                VStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LinearGradient(colors: [LilaSTheme.lilac.opacity(0.75), LilaSTheme.roseMist.opacity(0.60)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(height: 28)
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .frame(width: 34, height: 10)
                }
                .padding(8)
            }
        }
        .clipShape(shape)
    }

    // MARK: - 1b. Bundled Dynamic Engine Frameworks

    private var bundledEnginesCard: some View {
        settingsCard(title: "内置运行引擎", subtitle: "每个引擎独立隔离为嵌入式 .framework，按需动态加载") {
            VStack(spacing: 11) {
                ForEach(Array(EngineRegistry.allDescriptors.enumerated()), id: \.element.id) { idx, eng in
                    if idx > 0 {
                        Divider().opacity(0.30)
                    }
                    HStack(spacing: 10) {
                        Circle()
                            .fill(eng.isInstalled ? Color.green : Color.secondary.opacity(0.35))
                            .frame(width: 8, height: 8)
                            .shadow(color: eng.isInstalled ? .green.opacity(0.6) : .clear, radius: 4)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(eng.displayName)
                                .font(.subheadline.weight(.medium))
                            Text(eng.licenseSummary)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        // [Muse 2026-12-11] 未内置引擎（含开发中的 ONS）如实标「开发中」，
                        // 原文是「规划中」；框架随包内置后自动变「已内置就绪」。
                        Text(eng.isInstalled ? "已内置就绪" : "开发中")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(eng.isInstalled ? Color.green : .secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                (eng.isInstalled ? Color.green : Color.secondary).opacity(0.14),
                                in: Capsule()
                            )
                    }
                }
            }
        }
    }

    // MARK: - 2. Live Chinese Font Workshop (Galgame Dialogue Preview)

    private var fontWorkshopCard: some View {
        // [Codex 2026-12-13] 原行将 Swift 闭合符号注释掉，恢复调用，保留 AriaS 文案。
        // settingsCard(title: "中文字体工坊", subtitle: "将 .ttf / .otf / .ttc 放入「文件 → AriaS → Fonts」即可实时试看" // [Muse 2026-12-13] 原 LilaSGal，改名 AriaS) {
        settingsCard(title: "中文字体工坊", subtitle: "将 .ttf / .otf / .ttc 放入「文件 → AriaS → Fonts」即可实时试看") {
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
        settingsCard(title: "中文汉化默认配置") {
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
        settingsCard(title: "极简全屏手势") {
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

    // MARK: - 4b. Engine Launch Diagnostics Log

    private var diagnosticsCard: some View {
        // [Codex 2026-12-13] 原行将 Swift 闭合符号注释掉，恢复调用，保留 AriaS 文案。
        // settingsCard(title: "启动诊断日志", subtitle: "实时落盘至「文件 → AriaS → Logs」，遇闪退或报错可一键复制定位" // [Muse 2026-12-13] 原 LilaSGal，改名 AriaS) {
        settingsCard(title: "启动诊断日志", subtitle: "实时落盘至「文件 → AriaS → Logs」，遇闪退或报错可一键复制定位") {
            Button {
                LilaSHaptics.light()
                showDiagnosticsLog = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(LilaSTheme.lilac)
                        .frame(width: 34, height: 34)
                        .background(LilaSTheme.lilac.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("查看 / 复制上次启动日志")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("包含框架加载、引擎日志与异常信号轨迹")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(ScalePressButtonStyle(pressedScale: 0.98))
        }
    }

    // MARK: - 5. Rust Core & Architecture Status

    private var coreArchitectureCard: some View {
        settingsCard(title: "核心架构与合规状态") {
            VStack(spacing: 11) {
                HStack {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 8, height: 8)
                            .shadow(color: .green.opacity(0.65), radius: 4)
                        Text("Rust 内核")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(LilaSCoreBridge.versionString)
                        .font(.caption.monospaced().weight(.medium))
                }
                Divider().opacity(0.35)
                statusRow(
                    "App 版本",
                    "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"))"
                )
                Divider().opacity(0.35)
                statusRow("C ABI 协议", "v\(LilaSCoreBridge.abiVersion)")
                Divider().opacity(0.35)
                statusRow("渲染管线", "SwiftUI + Metal 三模宿主")
                Divider().opacity(0.35)
                statusRow("JIT 需求", "零 JIT（通用自签 / 商店兼容）")
                Divider().opacity(0.35)
                // [Muse 2026-12-11] 原文：「零 GPL / AGPL；后续接入的嵌入式引擎框架严格限定 MIT / Apache-2.0 / BSD / ISC / MPL-2.0」；
                // 原因：ONS 已作为唯一 GPL 例外内置（独立框架、附 GPL 文本与上游声明），原文与事实矛盾（UI 审查事实错误项）。
                Text("AriaS 外壳与 Rust 核心均为 100% 干净自研（Clean-room）；嵌入式引擎以 MIT / Apache-2.0 / BSD / ISC / MPL-2.0 合规开源实现为主，ONS 为唯一 GPL 例外（独立框架，包内附 GPL 文本与上游声明）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
                // [Muse 2026-12-13] 改名署名：AriaS 为主名，LilaS 为品牌衬托（Yi 拍板，类似 by LilaS）
                Text("AriaS by LilaS")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
            }
        }
    }

    private func statusRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.medium))
        }
    }

    // MARK: - [DSH-AUTO-MODAL 20261208] 游戏体验
    // TODO(Neon): 这张卡片的**位置、文案、视觉样式归 Neon 重做**。
    //              苏苏这里只提供逻辑与一个最小可用卡片（默认关，不影响现有行为）；
    //              要挪到别的分组、换图标/配色/说明，直接改这个 gameplayCard 即可。

    private var gameplayCard: some View {
        settingsCard(title: "游戏体验", subtitle: "提示弹窗的自动处理") {
            Toggle(isOn: $autoConfirmInfoModal) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("自动确认游戏提示")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                    Text("仅自动关闭 Information / 提示类弹窗；报错与选择框不会自动确认。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .tint(LilaSTheme.lilac)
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
                .background(
                    LilaSTheme.cardFill(for: colorScheme),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(LilaSTheme.hairline(for: colorScheme), lineWidth: 0.6)
                }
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
