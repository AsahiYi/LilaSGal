import SwiftUI
import UIKit

// MARK: - 1. Supported Engines Subpage (Names Only, Clean Directory)

struct SupportedEnginesView: View {
    private let engineNames: [String] = [
        "KiriKiri2 (吉里吉里)",
        "Artemis Engine",
        "Siglus / RealLive / AVG32",
        "BGI / Ethornell",
        "FVP / Favorite",
        "SoftPAL",
        "CMVS / CVNS",
        "NScripter / ONScripter",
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
        .navigationTitle("游戏引擎")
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
    @AppStorage("lilas.appearanceMode") private var appearanceRaw: String = AppearanceMode.system.rawValue
    @State private var activeIconChoice: AriaSAppIconChoice = .from(alternateName: UIApplication.shared.alternateIconName)
    @State private var iconSwitchError: String?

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
                            Text("开屏动画")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                            Text("切换浅色 / 黑色 / 跟随系统时，启动自动播放对应 LilaS 动画；轻点卡片可完整预览。")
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
    }

    private var appIconPickerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("应用图标")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                Text("默认跟随 iPhone 桌面自动切换浅色、深色与液态玻璃；也可手动锁定为单一图标。")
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
                        .foregroundStyle(.red)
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

                Text(choice.title)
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
        guard choice != activeIconChoice else {
            LilaSHaptics.light()
            return
        }
        guard UIApplication.shared.supportsAlternateIcons else {
            iconSwitchError = "当前设备暂不支持切换桌面图标。"
            return
        }
        LilaSHaptics.selection()
        iconSwitchError = nil
        UIApplication.shared.setAlternateIconName(choice.alternateIconName) { error in
            Task { @MainActor in
                if let error {
                    iconSwitchError = "切换图标失败：\(error.localizedDescription)"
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
                        Text(skin.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        if isActive {
                            Text("当前")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(LilaSTheme.lilac, in: Capsule())
                        }
                    }
                    Text(skin.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 6)

                Label("完整预览", systemImage: "play.fill")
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
    var body: some View {
        ZStack {
            AmbientBackdropView(accentColor: LilaSTheme.lilac)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("轻点悬浮球圆形展开快捷操作，长按进入完整控制菜单，按住拖动可自由停靠。")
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
        .navigationTitle("游戏悬浮球")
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
                        storageRow("本地导入游戏", bytes: breakdown.gamesBytes, icon: "opticaldisc")
                        Divider().opacity(0.24)
                        storageRow("存档备份快照", bytes: breakdown.savesBytes, icon: "externaldrive.fill")
                        Divider().opacity(0.24)
                        storageRow("引擎与封面缓存", bytes: breakdown.cacheBytes, icon: "tray.full")
                        Divider().opacity(0.24)
                        storageRow("启动诊断日志", bytes: breakdown.logsBytes, icon: "doc.text")
                        Divider().opacity(0.32)
                        HStack {
                            Text("总计占用")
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
                                Text("清理引擎缓存与诊断日志")
                                Spacer()
                                Text(formatBytes(breakdown.cacheBytes + breakdown.logsBytes))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .font(.subheadline.weight(.medium))
                            .padding(.vertical, 4)
                        }
                        .disabled(isLoading || (breakdown.cacheBytes + breakdown.logsBytes == 0))

                        Text("仅清理临时预处理缓存与诊断日志，绝不删除你的游戏文件或存档备份。")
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
        .navigationTitle("存储与缓存")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refreshBreakdown() }
        .confirmationDialog("确认清理缓存？", isPresented: $showClearCacheConfirm, titleVisibility: .visible) {
            Button("清理缓存与日志", role: .destructive) {
                Task { await clearCaches() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("不会影响已导入的游戏文件和存档快照；部分引擎下次启动时会自动重建缓存。")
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
            Text(isLoading ? "计算中…" : formatBytes(bytes))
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
        let logURL = LaunchDiagnostics.lastLaunchLogURL
        let cachesRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            if let ariaCache = cachesRoot?.appendingPathComponent("AriaS", isDirectory: true),
               fm.fileExists(atPath: ariaCache.path) {
                try? fm.removeItem(at: ariaCache)
            }
            if fm.fileExists(atPath: logURL.path) {
                try? fm.removeItem(at: logURL)
            }
        }.value
        LilaSHaptics.light()
        clearedBanner = "缓存与诊断日志已清理"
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

// MARK: - 5. Privacy & Compliance Notice Subpage (App Store Guideline 4.2 / 5.1)

struct PrivacyComplianceView: View {
    var body: some View {
        ZStack {
            AmbientBackdropView(accentColor: LilaSTheme.lilac)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    sectionBlock(
                        title: "纯本地离线运行 · 零数据收集",
                        body: "AriaS by LilaS 不注册账号、不接入第三方广告或统计追踪 SDK，也不会上传你的游戏文件、存档、阅读进度或个人设备信息。所有游戏目录、存档快照和字体均仅保存在你的设备本地。"
                    )
                    sectionBlock(
                        title: "联网行为说明",
                        body: "除你在游戏详情页主动点击「在线匹配封面」时会按游戏标题向公开元数据库发起单次查询外，应用不会在后台主动联网。你随时可以仅使用本地封面。"
                    )
                    sectionBlock(
                        title: "版权与内容免责声明",
                        body: "AriaS by LilaS 是一款跨引擎视觉小说本地播放器，应用本身不内置、不提供、也不分发任何游戏作品、脚本、美术或音频版权内容。请仅导入并游玩你合法持有正版授权的个人备份副本。"
                    )
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .lilasSoftScrollEdges()
        }
        .navigationTitle("隐私与免责声明")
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

// MARK: - 6. Open-Source & Authorized Engine Licenses Subpage

struct OpenSourceLicensesView: View {
    private let engines = EngineRegistry.allDescriptors

    var body: some View {
        ZStack {
            AmbientBackdropView(accentColor: LilaSTheme.lilac)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(Array(engines.enumerated()), id: \.element.id) { idx, engine in
                        if idx > 0 {
                            Divider().opacity(0.24).padding(.leading, 16)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(engine.displayName)
                                .font(.subheadline.weight(.semibold))
                            Text(engine.licenseSummary)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    Divider().opacity(0.24).padding(.leading, 16)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Noto Sans CJK (Embedded Fallback Font)")
                            .font(.subheadline.weight(.semibold))
                        Text("SIL Open Font License 1.1 (OFL-1.1)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .lilasGlassCard(cornerRadius: 24)
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .lilasSoftScrollEdges()
        }
        .navigationTitle("开源许可与授权")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 7. Gestures Guide Subpage

struct GesturesGuideView: View {
    private let rows: [(icon: String, title: String, desc: String)] = [
        ("hand.tap.fill", "单指轻点 / 滑动", "左键点击、推进剧情或拖动游戏内滑块"),
        ("hand.point.up.left.fill", "双指轻点", "触发游戏右键菜单 / 取消"),
        ("arrow.up.and.down", "双指上下滑动", "模拟鼠标滚轮，用于查看历史对话"),
        ("ellipsis.circle.fill", "悬浮球轻点", "就地圆形展开 Liquid Glass 快捷操作球"),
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
                                Text(row.title)
                                    .font(.subheadline.weight(.semibold))
                                Text(row.desc)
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
        .navigationTitle("手势与操控指南")
        .navigationBarTitleDisplayMode(.inline)
    }
}
