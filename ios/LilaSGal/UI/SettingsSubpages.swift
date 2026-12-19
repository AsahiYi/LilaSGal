import SwiftUI
import UIKit

// MARK: - 1. Supported Engines Subpage (Names Only, Clean Directory)

struct SupportedEnginesView: View {
    @Environment(\.appLanguage) private var lang
    private let engineNames: [String] = [
        "KiriKiri2 (吉里吉里)",
        "Artemis Engine",
        "Siglus / RealLive / AVG32",
        "BGI / Ethornell",
        "FVP / Favorite",
        "SoftPAL",
        "CMVS / CVNS",
        "NScripter / ONScripter",
        "Leaf (WHITE ALBUM 2)",
        "Ren'Py",
        "CatSystem2",
        "QLIE",
        "WillPlus / AdvHD",
        "AliceSoft System 4",
        "System-NNN",
        "CIRCUS ADV32",
        "LiveMaker",
        "Majiro",
        "Musica (minori)",
        "N2System (Nitro+)",
        "Malie",
        "ExHibit",
        "RPG Maker XP / VX / VXAce",
        "RPG Maker 2000 / 2003",
        "RPG Maker MV",
        "RPG Maker MZ",
        "WOLF RPG Editor",
        "TyranoScript",
        "WebGAL",
        "Flash",
    ]

    var body: some View {
        ZStack {
            AmbientBackdropView(accentColor: LilaSTheme.lilac)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(Array(engineNames.enumerated()), id: \.offset) { idx, name in
                        if idx > 0 {
                            Divider().opacity(0.26).padding(.leading, 16)
                        }
                        HStack {
                            Text(name)
                                .font(.system(size: 15, weight: .medium, design: .rounded))
                                .foregroundStyle(.primary)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                    }
                }
                .lilasGlassCard(cornerRadius: 24)
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .lilasSoftScrollEdges()
        }
        .navigationTitle(lang.t("游戏引擎"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 2. LilaS Intro Animation & App Icon Subpage

private enum AriaSAppIconChoice: String, CaseIterable, Identifiable {
    case system
    case light
    case dark
    case tinted

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        case .tinted: return "纯色玻璃"
        }
    }

    /// `nil` restores the primary three-state `AppIcon` (automatic Light / Dark / Tinted).
    var alternateIconName: String? {
        switch self {
        case .system: return nil
        case .light: return "AppIconLight"
        case .dark: return "AppIconDark"
        case .tinted: return "AppIconTinted"
        }
    }

    static func from(alternateName: String?) -> AriaSAppIconChoice {
        switch alternateName {
        case "AppIconLight": return .light
        case "AppIconDark": return .dark
        case "AppIconTinted": return .tinted
        default: return .system
        }
    }
}

private struct DiagonalBottomRightMask: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

struct BrandIntroSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appLanguage) private var lang
    @AppStorage("lilas.appearanceMode") private var appearanceRaw: String = AppearanceMode.system.rawValue
    @State private var activeIconChoice: AriaSAppIconChoice = .from(alternateName: UIApplication.shared.alternateIconName)
    @State private var iconSwitchError: String?
    @State private var isSwitchingIcon = false

    private var currentAppearance: AppearanceMode {
        AppearanceMode(rawValue: appearanceRaw) ?? .system
    }

    private let orderedSkins: [BrandIntroSkin] = [.lightSolidHD, .lightOutlineHD, .darkHD]

    var body: some View {
        ZStack {
            AmbientBackdropView(accentColor: LilaSTheme.lilac)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(lang.t("开屏动画"))
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                            Text(lang.t("切换浅色 / 黑色 / 跟随系统时，启动自动播放对应 LilaS 动画；轻点卡片可完整预览。"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 4)

                        VStack(spacing: 14) {
                            ForEach(orderedSkins) { skin in
                                skinPreviewRow(skin)
                            }
                        }
                        .padding(14)
                        .lilasGlassCard(cornerRadius: 24)
                    }

                    appIconPickerSection
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .lilasSoftScrollEdges()
        }
        .navigationTitle("LilaS")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            activeIconChoice = .from(alternateName: UIApplication.shared.alternateIconName)
            for skin in orderedSkins {
                BrandIntroAssetCache.shared.prewarm(skin: skin)
            }
        }
        .onDisappear {
            BrandIntroAssetCache.shared.evictAll()
        }
    }

    private var appIconPickerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(lang.t("应用图标"))
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                Text(lang.t("默认跟随 iPhone 桌面自动切换浅色、深色与液态玻璃；也可手动锁定为单一图标。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ForEach(AriaSAppIconChoice.allCases) { choice in
                        appIconTile(choice)
                    }
                }

                if let iconSwitchError {
                    Text(iconSwitchError)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .lilasGlassCard(cornerRadius: 24)
        }
    }

    private func appIconTile(_ choice: AriaSAppIconChoice) -> some View {
        let isSelected = (activeIconChoice == choice)
        let squircle = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            selectAppIcon(choice)
        } label: {
            VStack(spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    appIconArtwork(choice)
                        .frame(width: 58, height: 58)
                        .clipShape(squircle)
                        .overlay {
                            squircle.strokeBorder(
                                colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10),
                                lineWidth: 0.6
                            )
                        }
                        .padding(3)
                        .overlay {
                            RoundedRectangle(cornerRadius: 17, style: .continuous)
                                .strokeBorder(
                                    isSelected ? LilaSTheme.lilac : Color.clear,
                                    lineWidth: 2.0
                                )
                        }
                        .shadow(
                            color: isSelected ? LilaSTheme.lilac.opacity(0.28) : Color.black.opacity(colorScheme == .dark ? 0.28 : 0.08),
                            radius: isSelected ? 7 : 4,
                            x: 0,
                            y: 2
                        )

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white, LilaSTheme.lilac)
                            .offset(x: 2, y: 2)
                    }
                }

                Text(lang.t(choice.title))
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium, design: .rounded))
                    .foregroundStyle(isSelected ? LilaSTheme.lilac : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressButtonStyle(pressedScale: 0.94))
        .accessibilityIdentifier("settings.appIcon.\(choice.rawValue)")
    }

    @ViewBuilder
    private func appIconArtwork(_ choice: AriaSAppIconChoice) -> some View {
        switch choice {
        case .system:
            ZStack {
                Image("AppIconPreviewLight")
                    .resizable()
                    .scaledToFill()
                Image("AppIconPreviewDark")
                    .resizable()
                    .scaledToFill()
                    .clipShape(DiagonalBottomRightMask())
            }
        case .light:
            Image("AppIconPreviewLight")
                .resizable()
                .scaledToFill()
        case .dark:
            Image("AppIconPreviewDark")
                .resizable()
                .scaledToFill()
        case .tinted:
            Image("AppIconPreviewTinted")
                .resizable()
                .scaledToFill()
        }
    }

    private func selectAppIcon(_ choice: AriaSAppIconChoice) {
        guard !isSwitchingIcon else { return }
        guard choice != activeIconChoice else {
            LilaSHaptics.light()
            return
        }
        guard UIApplication.shared.supportsAlternateIcons else {
            iconSwitchError = lang.t("当前设备暂不支持切换桌面图标。")
            return
        }
        LilaSHaptics.selection()
        isSwitchingIcon = true
        iconSwitchError = nil
        let currentLang = lang
        UIApplication.shared.setAlternateIconName(choice.alternateIconName) { error in
            Task { @MainActor in
                isSwitchingIcon = false
                if let error {
                    let nsError = error as NSError
                    let isContainerPermError = nsError.code == -54
                        || error.localizedDescription.contains("-54")
                    if isContainerPermError {
                        iconSwitchError = currentLang.t("当前为容器侧载环境，系统限制无法修改桌面图标；独立安装或上架版可正常切换。")
                    } else {
                        iconSwitchError = error.localizedDescription
                    }
                    activeIconChoice = .from(alternateName: UIApplication.shared.alternateIconName)
                } else {
                    withAnimation(LilaSMotion.snappy) {
                        activeIconChoice = choice
                    }
                }
            }
        }
    }

    private func skinPreviewRow(_ skin: BrandIntroSkin) -> some View {
        let isActive = (BrandIntroSkin.forAppearance(currentAppearance) == skin)
        return Button {
            LilaSHaptics.light()
            BrandIntroPreviewPresenter.present(skin: skin)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(skin.isLight ? Color.white : Color.black)
                    if let artwork = skin.fullArtworkImage {
                        Image(uiImage: artwork)
                            .resizable()
                            .scaledToFit()
                            .padding(5)
                    } else {
                        Text("LilaS")
                            .font(.system(size: 13, weight: .semibold, design: .serif))
                            .italic()
                            .foregroundStyle(skin.isLight ? LilaSTheme.lilac : .white)
                    }
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isActive ? LilaSTheme.lilac : (skin.isLight ? Color.black.opacity(0.12) : Color.white.opacity(0.18)),
                            lineWidth: isActive ? 1.8 : 0.8
                        )
                }
                .frame(width: 76, height: 56)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(lang.t(skin.title))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        if isActive {
                            Text(lang.t("当前"))
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(LilaSTheme.lilac, in: Capsule())
                        }
                    }
                    Text(lang.t(skin.subtitle))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 6)

                Label(lang.t("完整预览"), systemImage: "play.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(LilaSTheme.lilac, in: Capsule())
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressButtonStyle(pressedScale: 0.97))
    }
}

// MARK: - 3. Floating Ball Subpage

struct FloatingBallSettingsView: View {
    @Environment(\.appLanguage) private var lang

    var body: some View {
        ZStack {
            AmbientBackdropView(accentColor: LilaSTheme.lilac)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    Text(lang.t("轻点悬浮球圆形展开快捷操作，长按进入完整控制菜单，按住拖动可自由停靠。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)

                    FloatingMenuPreferences()
                        .padding(16)
                        .lilasGlassCard(cornerRadius: 24)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .lilasSoftScrollEdges()
        }
        .navigationTitle(lang.t("游戏悬浮球"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 4. Storage & Cache Management Subpage (App Store Essential)

private struct StorageBreakdown {
    var gamesBytes: Int64 = 0
    var savesBytes: Int64 = 0
    var cacheBytes: Int64 = 0
    var logsBytes: Int64 = 0

    var totalBytes: Int64 { gamesBytes + savesBytes + cacheBytes + logsBytes }
}

struct StorageManagementView: View {
    @ObservedObject var store: GameLibraryStore
    @Environment(\.appLanguage) private var lang
    @State private var breakdown = StorageBreakdown()
    @State private var isLoading = true
    @State private var showClearCacheConfirm = false
    @State private var clearedBanner: String?

    var body: some View {
        ZStack {
            AmbientBackdropView(accentColor: LilaSTheme.lilac)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 18) {
                    VStack(spacing: 12) {
                        storageRow(lang.t("本地导入游戏"), bytes: breakdown.gamesBytes, icon: "opticaldisc")
                        Divider().opacity(0.24)
                        storageRow(lang.t("存档备份快照"), bytes: breakdown.savesBytes, icon: "externaldrive.fill")
                        Divider().opacity(0.24)
                        storageRow(lang.t("引擎与封面缓存"), bytes: breakdown.cacheBytes, icon: "tray.full")
                        Divider().opacity(0.24)
                        storageRow(lang.t("启动诊断日志"), bytes: breakdown.logsBytes, icon: "doc.text")
                        Divider().opacity(0.32)
                        HStack {
                            Text(lang.t("总计占用"))
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            if isLoading {
                                ProgressView().controlSize(.small)
                            } else {
                                Text(formatBytes(breakdown.totalBytes))
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(LilaSTheme.lilac)
                            }
                        }
                    }
                    .padding(16)
                    .lilasGlassCard(cornerRadius: 24)

                    VStack(alignment: .leading, spacing: 10) {
                        Button(role: .destructive) {
                            showClearCacheConfirm = true
                        } label: {
                            HStack {
                                Image(systemName: "trash")
                                Text(lang.t("清理引擎缓存与诊断日志"))
                                Spacer()
                                Text(formatBytes(breakdown.cacheBytes + breakdown.logsBytes))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .font(.subheadline.weight(.medium))
                            .padding(.vertical, 4)
                        }
                        .disabled(isLoading || (breakdown.cacheBytes + breakdown.logsBytes == 0))

                        Text(lang.t("仅清理临时预处理缓存与诊断日志，绝不删除你的游戏文件或存档备份。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if let clearedBanner {
                            Text(clearedBanner)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.green)
                        }
                    }
                    .padding(16)
                    .lilasGlassCard(cornerRadius: 24)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .lilasSoftScrollEdges()
        }
        .navigationTitle(lang.t("存储与缓存"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await refreshBreakdown() }
        .confirmationDialog(lang.t("确认清理缓存？"), isPresented: $showClearCacheConfirm, titleVisibility: .visible) {
            Button(lang.t("清理缓存与日志"), role: .destructive) {
                Task { await clearCaches() }
            }
            Button(lang.t("取消"), role: .cancel) {}
        } message: {
            Text(lang.t("不会影响已导入的游戏文件和存档快照；部分引擎下次启动时会自动重建缓存。"))
        }
    }

    private func storageRow(_ title: String, bytes: Int64, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(LilaSTheme.lilac)
                .frame(width: 22)
            Text(title)
                .font(.subheadline)
            Spacer()
            Text(isLoading ? lang.t("计算中…") : formatBytes(bytes))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func refreshBreakdown() async {
        isLoading = true
        let gamesDir = store.documentsGamesDir
        let savesDir = store.saveBackupsRootDir
        let logURL = LaunchDiagnostics.lastLaunchLogURL
        let cachesRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first

        let result = await Task.detached(priority: .utility) { () -> StorageBreakdown in
            var stats = StorageBreakdown()
            stats.gamesBytes = Self.sizeOfDirectory(gamesDir)
            stats.savesBytes = Self.sizeOfDirectory(savesDir)
            if let cachesRoot {
                stats.cacheBytes = Self.sizeOfDirectory(cachesRoot.appendingPathComponent("AriaS", isDirectory: true))
            }
            if let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
               let fileSize = attrs[.size] as? NSNumber {
                stats.logsBytes = fileSize.int64Value
            }
            return stats
        }.value

        breakdown = result
        isLoading = false
    }

    private func clearCaches() async {
        let cachesRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            if let ariaCache = cachesRoot?.appendingPathComponent("AriaS", isDirectory: true),
               fm.fileExists(atPath: ariaCache.path) {
                try? fm.removeItem(at: ariaCache)
            }
            LaunchDiagnostics.clearLog()
        }.value
        LilaSHaptics.light()
        clearedBanner = lang.t("缓存与诊断日志已清理")
        await refreshBreakdown()
    }

    nonisolated private static func sizeOfDirectory(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path),
              let enumerator = fm.enumerator(
                at: url,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
              ) else {
            return 0
        }
        var total: Int64 = 0
        for case let item as URL in enumerator {
            guard let vals = try? item.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  vals.isRegularFile == true,
                  let sz = vals.fileSize else { continue }
            total += Int64(sz)
        }
        return total
    }
}

// MARK: - 5. Privacy & Compliance Notice Subpage (Detailed 6-Section Edition)

struct PrivacyComplianceView: View {
    @Environment(\.appLanguage) private var lang

    private let sections: [(title: String, body: String)] = [
        (
            "1. 纯本地离线运行与零数据收集",
            "AriaS 是一款纯本地运行的视觉小说播放器。本应用无需注册账号，不接入任何第三方广告、数据分析或行为追踪 SDK，也不会向任何服务器上传你的游戏文件、存档、阅读进度、字体或设备标识信息。"
        ),
        (
            "2. 联网行为与明确边界",
            "本应用在常规使用与游玩期间完全离线。仅当你主动在作品详情页点击「在线自动匹配封面」时，应用才会按你确认的标题关键词向公开资料库（Bangumi / VNDB）发起单次封面查询；你随时可以选择仅使用本地或相册图片作为封面。"
        ),
        (
            "3. 本地文件访问与隐私保护",
            "应用仅在你通过系统文件选择器或「文件」App 主动导入目录、压缩包、字体或存档时读取对应文件。你可随时在「设置 → 存储与缓存管理」中查看占用并一键清理临时缓存与诊断日志，或直接通过系统「文件」App 管理与删除所有数据。"
        ),
        (
            "4. 版权归属与合法副本免责声明",
            "AriaS 仅提供跨引擎视觉小说本地播放环境，应用本身不内置、不附带、不提供下载，也不分发任何受版权保护的游戏作品、脚本、美术、配音或音乐资源。用户须确保所导入及游玩的全部游戏内容均为个人合法持有的正版副本，并独立承担相关版权与使用责任。"
        ),
        (
            "5. 兼容性、存档安全与责任限制",
            "由于各视觉小说引擎版本及民间补丁差异较大，本应用按「现状」提供，无法保证全部第三方作品或改版补丁 100% 无误运行。建议定期使用内置「存档备份」导出重要存档至本地「文件」或 iCloud，以防卸载或异常退出造成进度丢失。"
        ),
        (
            "6. 声明更新与反馈联系",
            "本隐私与免责声明可能随版本迭代更新。若你在合规、版权或隐私方面有任何疑问或权利通知，请通过应用商店支持页或官方网站支持渠道与开发者联系，我们将及时核实并处理。"
        ),
    ]

    var body: some View {
        ZStack {
            AmbientBackdropView(accentColor: LilaSTheme.lilac)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(sections.enumerated()), id: \.offset) { _, sec in
                        sectionBlock(title: lang.t(sec.title), body: lang.t(sec.body))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .lilasSoftScrollEdges()
        }
        .navigationTitle(lang.t("隐私与免责声明"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func sectionBlock(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(body)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineSpacing(4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .lilasGlassCard(cornerRadius: 22)
    }
}

// MARK: - 6. Third-Party Components & Acknowledgements Subpage (Clean & Restrained)

struct OpenSourceLicensesView: View {
    @Environment(\.appLanguage) private var lang

    private let items: [(title: String, desc: String)] = [
        (
            "关于第三方组件",
            "AriaS 由独立开发者打造，内部集成了多项开放源代码或获合法授权的媒体解码、渲染运行环境与中文字体组件。我们尊重并遵循各上游项目与原作者的版权归属及对应许可协议。"
        ),
        (
            "多引擎视觉小说运行环境",
            "提供 KiriKiri2、Artemis、Siglus / RealLive、BGI / Ethornell、FVP、SoftPAL、CMVS、NScripter / ONScripter、Leaf 及 CrySirror 等跨平台运行兼容支持。"
        ),
        (
            "音视频与图像解码基础库",
            "采用业界通用的开源多媒体与压缩解码组件（包括 OpenAL Soft、Ogg / Vorbis / Opus、libpng、libjpeg-turbo、zlib、FreeType 等）提供本地音频与素材渲染支持。"
        ),
        (
            "内置回退字体 · Noto Sans CJK",
            "用于未指定自定义字体时的清晰中日文显示，遵循 SIL Open Font License 1.1。"
        ),
    ]

    var body: some View {
        ZStack {
            AmbientBackdropView(accentColor: LilaSTheme.lilac)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        VStack(alignment: .leading, spacing: 7) {
                            Text(lang.t(item.title))
                                .font(.subheadline.weight(.semibold))
                            Text(lang.t(item.desc))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineSpacing(4)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .lilasGlassCard(cornerRadius: 22)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .lilasSoftScrollEdges()
        }
        .navigationTitle(lang.t("第三方组件与致谢"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 7. Gestures Guide Subpage

struct GesturesGuideView: View {
    @Environment(\.appLanguage) private var lang

    private let rows: [(icon: String, title: String, desc: String)] = [
        ("hand.tap.fill", "单指轻点 / 滑动", "左键点击、推进剧情或拖动游戏内滑块"),
        ("hand.point.up.left.fill", "双指轻点", "触发游戏右键菜单 / 取消"),
        ("arrow.up.and.down", "双指上下滑动", "模拟鼠标滚轮，用于查看历史对话"),
        ("ellipsis.circle.fill", "悬浮球轻点", "就地圆形展开快捷操作球"),
        ("hand.tap", "悬浮球长按 / 三指轻点", "呼出完整游玩控制面板"),
        ("gamecontroller.fill", "蓝牙手柄（Xbox / DualSense / Switch Pro）", "A 推进 · B 右键 · X 快存 · Y 按住快进 · L1/R1 滚轮 · Menu 菜单"),
    ]

    var body: some View {
        ZStack {
            AmbientBackdropView(accentColor: LilaSTheme.lilac)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
                        if idx > 0 {
                            Divider().opacity(0.24).padding(.leading, 52)
                        }
                        HStack(spacing: 12) {
                            Image(systemName: row.icon)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(LilaSTheme.lilac)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(lang.t(row.title))
                                    .font(.subheadline.weight(.semibold))
                                Text(lang.t(row.desc))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                    }
                }
                .lilasGlassCard(cornerRadius: 24)
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .lilasSoftScrollEdges()
        }
        .navigationTitle(lang.t("手势与操控指南"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

#if !APP_STORE
// MARK: - 8. Support & Sponsor Subpage (Excluded from App Store Builds)

enum AfdianSponsorConfig {
    /// Update this single constant when your official Afdian creator link is ready.
    static let pageURLString = "https://afdian.com/a/AsahiYi"
}

struct SupportSponsorView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appLanguage) private var lang
    @State private var copiedLink = false

    var body: some View {
        ZStack {
            AmbientBackdropView(accentColor: LilaSTheme.lilac)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 16) {
                    VStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [LilaSTheme.lilac.opacity(0.28), LilaSTheme.roseMist.opacity(0.22)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 64, height: 64)

                            Image(systemName: "heart.fill")
                                .font(.system(size: 26, weight: .semibold))
                                .foregroundStyle(LilaSTheme.lilac)
                        }

                        Text(lang.t("支持 AriaS 持续维护"))
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .multilineTextAlignment(.center)

                        Text(lang.t("AriaS 由独立开发者利用业余时间持续维护，致力于在 iOS 上提供原生、优雅的多引擎视觉小说体验。全部核心游玩、本地导入与存档功能均完全免费开放；如果 AriaS 陪伴你度过了愉快的推剧时光，欢迎通过爱发电自愿赞助，助力更多引擎适配与体验打磨。"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineSpacing(4.5)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(20)
                    .lilasGlassCard(cornerRadius: 24)

                    VStack(spacing: 12) {
                        Button {
                            LilaSHaptics.medium()
                            if let url = URL(string: AfdianSponsorConfig.pageURLString) {
                                openURL(url)
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "bolt.heart.fill")
                                Text(lang.t("前往爱发电支持"))
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.caption.weight(.bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 14)
                            .background(
                                LinearGradient(
                                    colors: [LilaSTheme.lilac, Color(red: 0.56, green: 0.36, blue: 0.88)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                            )
                        }
                        .buttonStyle(ScalePressButtonStyle(pressedScale: 0.97))

                        Button {
                            LilaSHaptics.light()
                            UIPasteboard.general.string = AfdianSponsorConfig.pageURLString
                            copiedLink = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                copiedLink = false
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: copiedLink ? "checkmark.circle.fill" : "doc.on.doc")
                                    .foregroundStyle(LilaSTheme.lilac)
                                Text(copiedLink ? lang.t("已复制爱发电链接") : lang.t("复制爱发电链接"))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(AfdianSponsorConfig.pageURLString)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .background(
                                Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(16)
                    .lilasGlassCard(cornerRadius: 24)

                    VStack(alignment: .leading, spacing: 6) {
                        Label(lang.t("关于赞助与致谢"), systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LilaSTheme.lilac)
                        Text(lang.t("所有赞助均为纯自愿支持，用于覆盖开发与测试设备开销；赞助不会对未赞助用户的任何基础游玩功能设限。衷心感谢每一位让早春丁香继续绽放的支持者。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineSpacing(4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .lilasGlassCard(cornerRadius: 22)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .lilasSoftScrollEdges()
        }
        .navigationTitle(lang.t("支持与赞助"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
