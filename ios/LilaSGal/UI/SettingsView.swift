import SwiftUI
import UIKit

struct SettingsView: View {
    @ObservedObject var store: GameLibraryStore
    @AppStorage("lilas.appearanceMode") private var appearanceRaw: String = AppearanceMode.system.rawValue
    @AppStorage(AppLanguage.preferenceKey) private var appLanguageRaw: String = AppLanguage.system.rawValue
    @AppStorage("lilas.player.orientation") private var orientationPrefRaw: String = PlayerOrientationPreference.landscape.rawValue
    @AppStorage("lilas.player.aspectFill") private var defaultAspectFill = false
    @AppStorage(MetalUpscaleMode.preferenceKey) private var upscaleModeRaw: String = MetalUpscaleMode.native.rawValue
    @AppStorage("lilas.player.keepScreenAwake") private var keepScreenAwake = true
    @AppStorage(LilaSHaptics.preferenceKey) private var hapticsEnabled = true
    @AppStorage(LaunchDiagnostics.preference) private var debugEnabled = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appLanguage) private var lang
    @Environment(\.dismiss) private var dismiss
    @State private var showDiagnosticsLog = false

    private var appearanceMode: AppearanceMode {
        AppearanceMode(rawValue: appearanceRaw) ?? .system
    }

    private var upscaleMode: MetalUpscaleMode {
        MetalUpscaleMode(rawValue: upscaleModeRaw) ?? .native
    }

    private var appLanguageBinding: Binding<AppLanguage> {
        Binding(
            get: { AppLanguage(rawValue: appLanguageRaw) ?? .system },
            set: { appLanguageRaw = $0.rawValue }
        )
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
                    VStack(spacing: 18) {
                        appearanceCard
                        gameplayPreferencesCard
                        fontWorkshopCard
                        localizationCard
                        libraryAndEngineNavCard
                        diagnosticsCard
                        aboutCard
                        Spacer().frame(height: 32)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                }
                .lilasSoftScrollEdges()
            }
            .navigationTitle(lang.t("设置"))
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(lang.t("完成")) { dismiss() }
                }
            }
            .onAppear {
                store.refreshInstalledFonts()
            }
            .sheet(isPresented: $showDiagnosticsLog) {
                LaunchDiagnosticsSheet()
            }
        }
    }

    // MARK: - 1. Compact Liquid Glass Appearance Tiles

    private var appearanceCard: some View {
        settingsCard(title: lang.t("外观与色彩")) {
            VStack(spacing: 14) {
                HStack(spacing: 12) {
                    ForEach(AppearanceMode.allCases) { mode in
                        let isSelected = (appearanceMode == mode)
                        Button {
                            LilaSHaptics.selection()
                            withAnimation(LilaSMotion.snappy) {
                                appearanceRaw = mode.rawValue
                            }
                        } label: {
                            VStack(spacing: 7) {
                                appearanceTile(for: mode, isSelected: isSelected)
                                    .frame(height: 52)

                                HStack(spacing: 4) {
                                    Image(systemName: mode.iconName)
                                        .font(.system(size: 10, weight: .semibold))
                                    Text(lang.t(mode.title))
                                        .font(.system(size: 12, weight: isSelected ? .bold : .medium, design: .rounded))
                                }
                                .foregroundStyle(isSelected ? LilaSTheme.lilac : .secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(ScalePressButtonStyle(pressedScale: 0.95))
                    }
                }

                Divider().opacity(0.24)

                HStack(spacing: 10) {
                    Image(systemName: "globe")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(LilaSTheme.lilac)
                        .frame(width: 22)
                    Text(lang.t("语言"))
                        .font(.subheadline)
                    Spacer()
                    Picker(lang.t("语言"), selection: appLanguageBinding) {
                        ForEach(AppLanguage.allCases) { option in
                            Text(option.pickerLabel(in: lang)).tag(option)
                        }
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("settings.language")
                }

                Divider().opacity(0.24)

                NavigationLink {
                    BrandIntroSettingsView()
                } label: {
                    navRow(
                        icon: "sparkles",
                        title: "LilaS",
                        trailing: lang.t(BrandIntroSkin.forAppearance(appearanceMode).shortLabel)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func appearanceTile(for mode: AppearanceMode, isSelected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return ZStack {
            switch mode {
            case .light:
                Color(red: 0.96, green: 0.95, blue: 0.99).opacity(0.80)
                VStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(LinearGradient(
                            colors: [LilaSTheme.lilac.opacity(0.72), LilaSTheme.roseMist.opacity(0.58)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        .frame(height: 17)
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.09))
                        RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.09))
                    }
                    .frame(height: 10)
                }
                .padding(7)

            case .dark:
                Color(red: 0.06, green: 0.06, blue: 0.11).opacity(0.84)
                VStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(LinearGradient(
                            colors: [LilaSTheme.lilac.opacity(0.78), Color.indigo.opacity(0.60)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        .frame(height: 17)
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.16))
                        RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.16))
                    }
                    .frame(height: 10)
                }
                .padding(7)

            case .system:
                HStack(spacing: 0) {
                    Color(red: 0.96, green: 0.95, blue: 0.99).opacity(0.80)
                    Color(red: 0.06, green: 0.06, blue: 0.11).opacity(0.84)
                }
                VStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(LinearGradient(
                            colors: [LilaSTheme.lilac.opacity(0.74), LilaSTheme.roseMist.opacity(0.58)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        .frame(height: 17)
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .frame(width: 28, height: 8)
                }
                .padding(7)
            }
        }
        .clipShape(shape)
        .lilasGlassCard(cornerRadius: 14, tint: isSelected ? LilaSTheme.lilac.opacity(0.16) : nil, interactive: true)
        .overlay {
            shape.strokeBorder(
                isSelected ? LilaSTheme.lilac : LilaSTheme.hairline(for: colorScheme),
                lineWidth: isSelected ? 2.0 : 0.7
            )
        }
        .shadow(
            color: isSelected ? LilaSTheme.lilac.opacity(0.28) : .clear,
            radius: 8,
            x: 0,
            y: 3
        )
    }

    // MARK: - 2. Gameplay & Display Preferences

    private var gameplayPreferencesCard: some View {
        settingsCard(title: lang.t("游玩体验")) {
            VStack(spacing: 12) {
                HStack {
                    Text(lang.t("默认屏幕方向"))
                        .font(.subheadline)
                    Spacer()
                    Picker(lang.t("默认屏幕方向"), selection: $orientationPrefRaw) {
                        ForEach(PlayerOrientationPreference.allCases) { option in
                            Text(lang.t(option.label)).tag(option.rawValue)
                        }
                    }
                    .labelsHidden()
                }
                Divider().opacity(0.24)
                Toggle(lang.t("默认铺满全屏（裁切留边）"), isOn: $defaultAspectFill)
                    .font(.subheadline)
                Divider().opacity(0.24)
                VStack(alignment: .leading, spacing: 8) {
                    Text(lang.t("画质增强"))
                        .font(.subheadline)
                    Picker(lang.t("画质增强"), selection: $upscaleModeRaw) {
                        ForEach(MetalUpscaleMode.allCases) { mode in
                            Text(lang.t(mode.label)).tag(mode.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(lang.t(upscaleMode.detailHint))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider().opacity(0.24)
                Toggle(lang.t("游玩时防止自动锁屏"), isOn: $keepScreenAwake)
                    .font(.subheadline)
                Divider().opacity(0.24)
                Toggle(lang.t("触感反馈"), isOn: $hapticsEnabled)
                    .font(.subheadline)
                Divider().opacity(0.24)
                NavigationLink {
                    FloatingBallSettingsView()
                } label: {
                    navRow(icon: "circle.dashed", title: lang.t("游戏悬浮球"), trailing: lang.t("外观与位置"))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 3. Live Chinese Font Workshop

    private var fontWorkshopCard: some View {
        settingsCard(title: lang.t("对话字体"), subtitle: lang.t("将字体放入「文件 → AriaS → Fonts」。支持自定义字体的游戏会使用此选择。")) {
            VStack(alignment: .leading, spacing: 14) {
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

                        Text(lang.t("「晚风掠过丁香花丛，今晚也一起推完这一章吧。」"))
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
                .frame(height: 124)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        fontPill(title: lang.t("系统默认"), fileName: nil)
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

    // MARK: - 4. Default Script Text Encoding (Anti-Mojibake for Legacy Engines)

    private var localizationCard: some View {
        settingsCard(title: lang.t("文字编码")) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(lang.t("新导入游戏默认编码"))
                        .font(.subheadline.weight(.medium))
                    Text(lang.t("仅用于老引擎防乱码（如对话出现火星文时切换），不影响软件界面语言。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                Picker(lang.t("文字编码"), selection: $store.defaultEncoding) {
                    ForEach(TextEncodingOption.allCases) { opt in
                        Text(lang.t(opt.displayName)).tag(opt)
                    }
                }
                .labelsHidden()
            }
        }
    }

    // MARK: - 5. Engines, Storage & Gestures Subpages

    private var libraryAndEngineNavCard: some View {
        settingsCard(title: lang.t("引擎与数据")) {
            VStack(spacing: 12) {
                NavigationLink {
                    SupportedEnginesView()
                } label: {
                    navRow(icon: "cpu", title: lang.t("游戏引擎"), trailing: nil)
                }
                .buttonStyle(.plain)

                Divider().opacity(0.24)

                NavigationLink {
                    StorageManagementView(store: store)
                } label: {
                    navRow(icon: "internaldrive", title: lang.t("存储与缓存管理"), trailing: nil)
                }
                .buttonStyle(.plain)

                Divider().opacity(0.24)

                NavigationLink {
                    GesturesGuideView()
                } label: {
                    navRow(icon: "hand.draw", title: lang.t("手势与操控指南"), trailing: nil)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 6. Diagnostics

    private var diagnosticsCard: some View {
        settingsCard(title: lang.t("问题排查")) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(lang.t("Debug 调试模式"), isOn: $debugEnabled)
                    .font(.subheadline)
                    .accessibilityIdentifier("settings.debug")
                    .onChange(of: debugEnabled) { _, enabled in
                        LaunchDiagnostics.setEnabled(enabled)
                    }
                if debugEnabled {
                    Text(lang.t("日志仅保存在本机，可能包含游戏名与文件路径，分享前请检查内容。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button {
                        showDiagnosticsLog = true
                    } label: {
                        Label(lang.t("查看与导出日志"), systemImage: "doc.text.magnifyingglass")
                            .font(.subheadline.weight(.medium))
                    }
                    .accessibilityIdentifier("settings.logs")
                }
            }
        }
    }

    // MARK: - 7. About, Privacy & Credits

    private var aboutCard: some View {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return settingsCard(title: lang.t("关于")) {
            VStack(spacing: 12) {
                LabeledContent("AriaS by LilaS", value: "\(version) (\(build))")
                    .font(.subheadline)
                #if !APP_STORE
                Divider().opacity(0.24)
                NavigationLink {
                    SupportSponsorView()
                } label: {
                    navRow(icon: "heart.fill", title: lang.t("支持与赞助"), trailing: lang.t("爱发电"))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.sponsor")
                #endif
                Divider().opacity(0.24)
                NavigationLink {
                    PrivacyComplianceView()
                } label: {
                    navRow(icon: "hand.raised", title: lang.t("隐私与免责声明"), trailing: nil)
                }
                .buttonStyle(.plain)
                Divider().opacity(0.24)
                NavigationLink {
                    OpenSourceLicensesView()
                } label: {
                    navRow(icon: "doc.plaintext", title: lang.t("第三方组件与致谢"), trailing: nil)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func navRow(icon: String, title: String, trailing: String?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(LilaSTheme.lilac)
                .frame(width: 22)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.primary)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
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
                .frame(maxWidth: .infinity, alignment: .leading)
                .lilasGlassCard(cornerRadius: 24)
        }
    }
}

struct LaunchDiagnosticsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang
    @State private var logText: String = ""
    @State private var copiedHint: Bool = false
    @State private var lastLogSig: (Int64, TimeInterval) = (-1, -1)

    private func reloadLogAsync(force: Bool = false) {
        Task.detached(priority: .userInitiated) {
            let sig = LaunchDiagnostics.logFileSignature()
            let shouldRead = await MainActor.run {
                force || sig.0 != lastLogSig.0 || sig.1 != lastLogSig.1
            }
            guard shouldRead else { return }
            let content = LaunchDiagnostics.readLastLaunchLog()
            await MainActor.run {
                lastLogSig = sig
                logText = content
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(logText.isEmpty ? lang.t("正在读取诊断日志…") : logText)
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            .navigationTitle(lang.t("启动诊断日志"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang.t("关闭")) { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ShareLink(item: LaunchDiagnostics.lastLaunchLogURL) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    Button {
                        reloadLogAsync(force: true)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    Button(copiedHint ? lang.t("已复制") : lang.t("复制")) {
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
                reloadLogAsync(force: true)
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled { break }
                    reloadLogAsync(force: false)
                }
            }
        }
    }
}
