import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

private struct SaveArchiveDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.zip] }
    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct GameDetailSheet: View {
    @State var game: GameItem
    @AppStorage(LaunchDiagnostics.preference) private var debugEnabled = false
    @ObservedObject var store: GameLibraryStore
    var onLaunch: ((GameItem) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appLanguage) private var lang

    @State private var artwork: LoadedArtwork?
    @State private var snapshots: [SaveSnapshotInfo] = []
    @State private var pendingRestoreSnapshot: SaveSnapshotInfo?
    @State private var showDeleteAlert = false
    @State private var showCoverSearchSheet = false
    @State private var showCompatibilityDoctor = false
    @State private var pickedPhotoItem: PhotosPickerItem? = nil
    @State private var exportSaveDoc: SaveArchiveDocument?
    @State private var exportSaveFilename = "AriaS-save.zip"
    @State private var showSaveExporter = false
    @State private var showSaveImporter = false

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackdropView(accentColor: artwork?.dominantColor ?? LilaSTheme.lilac)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 18) {
                        detailHeroHeader

                        // Basic Info & Title Edit
                        detailSectionCard(title: lang.t("作品信息")) {
                            VStack(spacing: 12) {
                                HStack {
                                    Text(lang.t("显示名称"))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    TextField(lang.t("作品名称"), text: $game.title)
                                        .multilineTextAlignment(.trailing)
                                        .font(.subheadline.weight(.medium))
                                }
                                Divider().opacity(0.35)
                                infoRow(lang.t("识别引擎"), game.engineName)
                                Divider().opacity(0.35)
                                if debugEnabled {
                                    infoRow(lang.t("渲染管线"), game.renderMode.label)
                                    Divider().opacity(0.35)
                                }
                                infoRow(lang.t("导入方式"), lang.t(game.importMode.badgeText))
                                if game.playSeconds > 0 {
                                    Divider().opacity(0.35)
                                    infoRow(lang.t("累计游玩"), formattedPlayDuration(game.playSeconds))
                                }
                                if debugEnabled, !game.entryFile.isEmpty {
                                    Divider().opacity(0.35)
                                    infoRow(lang.t("入口文件"), game.entryFile, monospaced: true)
                                }
                            }
                        }

                        // Online Cover Scraping & Photo Library Picker
                        detailSectionCard(title: lang.t("封面与元数据")) {
                            VStack(spacing: 12) {
                                Button {
                                    LilaSHaptics.light()
                                    showCoverSearchSheet = true
                                } label: {
                                    HStack {
                                        Image(systemName: "sparkles.rectangle.stack.fill")
                                            .foregroundStyle(LilaSTheme.lilac)
                                        Text(lang.t("在线搜索并选择封面（Bangumi / VNDB）"))
                                            .font(.subheadline.weight(.medium))
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .foregroundStyle(.primary)
                                .accessibilityIdentifier("detail.coverSearch")

                                Divider().opacity(0.35)

                                PhotosPicker(selection: $pickedPhotoItem, matching: .images) {
                                    HStack {
                                        Image(systemName: "photo.on.rectangle.angled")
                                            .foregroundStyle(LilaSTheme.lilac)
                                        Text(lang.t("从系统相册自选封面"))
                                            .font(.subheadline.weight(.medium))
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .foregroundStyle(.primary)

                                if game.customCoverFileName != nil {
                                    Divider().opacity(0.35)
                                    Button(role: .destructive) {
                                        LilaSHaptics.light()
                                        store.clearCustomCover(for: game)
                                        game.customCoverFileName = nil
                                        Task {
                                            artwork = await CoverArtworkCache.shared.load(for: game, store: store)
                                        }
                                    } label: {
                                        HStack {
                                            Image(systemName: "arrow.uturn.backward")
                                            Text(lang.t("清除自选封面（恢复本地或默认艺术封面）"))
                                                .font(.subheadline.weight(.medium))
                                            Spacer()
                                        }
                                    }
                                }
                            }
                        }

                        // Text Encoding & Font Card
                        detailSectionCard(title: lang.t("文本与字体")) {
                            VStack(spacing: 12) {
                                HStack {
                                    Text(lang.t("文字编码"))
                                        .font(.subheadline)
                                    Spacer()
                                    Picker(lang.t("文字编码"), selection: $game.encoding) {
                                        ForEach(TextEncodingOption.allCases) { opt in
                                            Text(lang.t(opt.displayName)).tag(opt)
                                        }
                                    }
                                    .labelsHidden()
                                }

                                Divider().opacity(0.35)

                                HStack {
                                    Text(lang.t("指定字体"))
                                        .font(.subheadline)
                                    Spacer()
                                    Picker(lang.t("指定字体"), selection: Binding(
                                        get: { game.customFontFileName ?? "" },
                                        set: { game.customFontFileName = $0.isEmpty ? nil : $0 }
                                    )) {
                                        Text(lang.t("跟随全局默认")).tag("")
                                        ForEach(store.installedFonts) { font in
                                            Text(font.displayName).tag(font.fileName)
                                        }
                                    }
                                    .labelsHidden()
                                }

                                if game.engineId == "krkr" {
                                    Divider().opacity(0.35)
                                    Button {
                                        LilaSHaptics.light()
                                        store.fixStartupTjs(for: game)
                                        if let latest = store.games.first(where: { $0.id == game.id }) {
                                            game.needsStartupTjs = latest.needsStartupTjs
                                        }
                                    } label: {
                                        HStack {
                                            Image(systemName: "wrench.and.screwdriver.fill")
                                                .foregroundStyle(LilaSTheme.lilac)
                                            Text(game.needsStartupTjs ? lang.t("检测到缺 startup.tjs，一键补全") : lang.t("检查 / 补全 startup.tjs"))
                                                .font(.subheadline.weight(.medium))
                                            Spacer()
                                            Image(systemName: "chevron.right")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    .foregroundStyle(.primary)
                                }
                            }
                        }

                        // Save Snapshots Time Machine Card
                        detailSectionCard(title: lang.t("存档备份")) {
                            VStack(alignment: .leading, spacing: 12) {
                                if game.engineId == "cmvs" {
                                    Text(lang.t("包含存档和游戏设置。重新导入后不会自动关联旧存档。"))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Button {
                                    LilaSHaptics.medium()
                                    store.backupSaves(for: game)
                                    snapshots = store.backupSnapshots(for: game)
                                } label: {
                                    HStack {
                                        Image(systemName: "externaldrive.badge.plus")
                                            .foregroundStyle(LilaSTheme.lilac)
                                        Text(lang.t("备份当前存档"))
                                            .font(.subheadline.weight(.semibold))
                                        Spacer()
                                    }
                                    .padding(.vertical, 4)
                                }
                                .foregroundStyle(.primary)

                                Divider().opacity(0.35)

                                HStack(spacing: 10) {
                                    Button {
                                        LilaSHaptics.light()
                                        if let packed = store.exportSaveArchiveData(for: game) {
                                            exportSaveFilename = packed.filename
                                            exportSaveDoc = SaveArchiveDocument(data: packed.data)
                                            showSaveExporter = true
                                        }
                                    } label: {
                                        Label(lang.t("导出到文件 / iCloud"), systemImage: "square.and.arrow.up")
                                            .font(.caption.weight(.semibold))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 8)
                                            .background(LilaSTheme.lilac.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .foregroundStyle(LilaSTheme.lilac)

                                    Button {
                                        LilaSHaptics.light()
                                        showSaveImporter = true
                                    } label: {
                                        Label(lang.t("从文件导入"), systemImage: "square.and.arrow.down")
                                            .font(.caption.weight(.semibold))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 8)
                                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .foregroundStyle(.primary)
                                }

                                if !snapshots.isEmpty {
                                    Divider().opacity(0.35)
                                    ForEach(snapshots) { snap in
                                        HStack(spacing: 8) {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(snap.name)
                                                    .font(.caption.monospaced().weight(.medium))
                                                Text(snap.formattedSize)
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            Button {
                                                LilaSHaptics.light()
                                                if let packed = store.exportSaveArchiveData(for: game, snapshot: snap) {
                                                    exportSaveFilename = packed.filename
                                                    exportSaveDoc = SaveArchiveDocument(data: packed.data)
                                                    showSaveExporter = true
                                                }
                                            } label: {
                                                Image(systemName: "square.and.arrow.up")
                                                    .font(.caption.weight(.semibold))
                                                    .padding(7)
                                                    .background(Color.primary.opacity(0.08), in: Circle())
                                            }
                                            .foregroundStyle(.secondary)

                                            Button("恢复") {
                                                LilaSHaptics.light()
                                                pendingRestoreSnapshot = snap
                                            }
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(LilaSTheme.lilac.opacity(0.16), in: Capsule())
                                            .foregroundStyle(LilaSTheme.lilac)
                                        }
                                    }
                                } else {
                                    Text("暂无快照。备份会单独保存在本机，也可导出 ZIP 到 iCloud Drive 跨设备同步。")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        // Compatibility Doctor & AI Repair Prompt Card (always visible)
                        detailSectionCard(title: lang.t("兼容与排查")) {
                            VStack(alignment: .leading, spacing: 10) {
                                Button {
                                    LilaSHaptics.light()
                                    showCompatibilityDoctor = true
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "stethoscope")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(LilaSTheme.lilac)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(lang.t("运行兼容体检并生成 AI 修复提示词"))
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.primary)
                                            Text(lang.t("自动检测 PC 目录嵌套、补丁冲突、乱码编码与报错，并生成已脱敏的 AI 改包提示词。"))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .multilineTextAlignment(.leading)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("detail.compatibilityDoctor")
                            }
                        }

                        // [Codex 2026-12-14] 原识别报告常驻，技术细节随 Debug 显示。
                        if debugEnabled {
                            // Rust Core Detection Confidence & Signals
                            detailSectionCard(title: "Rust 内核识别报告") {
                                VStack(alignment: .leading, spacing: 12) {
                                    HStack {
                                        Text("识别置信度")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Text("\(game.confidence)%")
                                            .font(.subheadline.monospaced().weight(.semibold))
                                            .foregroundStyle(LilaSTheme.lilac)
                                    }

                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(.secondary.opacity(0.18))
                                            Capsule()
                                                .fill(
                                                    LinearGradient(
                                                        colors: [LilaSTheme.lilac, LilaSTheme.roseMist],
                                                        startPoint: .leading,
                                                        endPoint: .trailing
                                                    )
                                                )
                                                .frame(width: geo.size.width * CGFloat(max(0, min(game.confidence, 100))) / 100.0)
                                        }
                                    }
                                    .frame(height: 6)

                                    if !game.signals.isEmpty {
                                        VStack(alignment: .leading, spacing: 6) {
                                            ForEach(game.signals, id: \.self) { sig in
                                                Text(sig)
                                                    .font(.caption2.monospaced())
                                                    .foregroundStyle(.secondary)
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 5)
                                                    .background(.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            }
                                        }
                                        .padding(.top, 2)
                                    }
                                }
                            }
                        }

                        // Destructive Action
                        Button(role: .destructive) {
                            LilaSHaptics.light()
                            showDeleteAlert = true
                        } label: {
                            HStack {
                                Image(systemName: "trash")
                                Text("从游戏库移除此作品")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .padding(.horizontal, 18)

                        Spacer().frame(height: 24)
                    }
                }
                .lilasSoftScrollEdges()

                if let banner = store.statusBanner {
                    VStack {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(LilaSTheme.lilacBright)
                            Text(banner)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .lilasGlassCapsule(interactive: false)
                        .padding(.top, 8)
                        .padding(.horizontal, 18)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
                }
            }
            .animation(LilaSMotion.snappy, value: store.statusBanner)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        LilaSHaptics.light()
                        store.updateGame(game)
                        dismiss()
                    }
                    .fontWeight(.semibold)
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
            .alert("确认恢复存档快照？", isPresented: Binding(
                get: { pendingRestoreSnapshot != nil },
                set: { if !$0 { pendingRestoreSnapshot = nil } }
            )) {
                Button("恢复并覆盖同名文件", role: .destructive) {
                    if let snap = pendingRestoreSnapshot {
                        store.restoreSaveSnapshot(snap, for: game)
                    }
                    pendingRestoreSnapshot = nil
                }
                Button("取消", role: .cancel) {
                    pendingRestoreSnapshot = nil
                }
            } message: {
                if let snap = pendingRestoreSnapshot {
                    Text("将把快照 \(snap.name)（\(snap.formattedSize)）写回此游戏的存档目录。")
                }
            }
            .onChange(of: pickedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        if store.saveCustomCoverImageData(data, for: game),
                           let latest = store.games.first(where: { $0.id == game.id }) {
                            game.customCoverFileName = latest.customCoverFileName
                            artwork = await CoverArtworkCache.shared.load(for: game, store: store)
                        }
                    }
                    pickedPhotoItem = nil
                }
            }
            .fileExporter(
                isPresented: $showSaveExporter,
                document: exportSaveDoc ?? SaveArchiveDocument(),
                contentType: .zip,
                defaultFilename: exportSaveFilename
            ) { result in
                exportSaveDoc = nil
                switch result {
                case .success:
                    store.showToast("存档压缩包已导出到文件 / iCloud")
                case .failure(let error):
                    store.showToast("导出取消或失败：\(error.localizedDescription)")
                }
            }
            .fileImporter(
                isPresented: $showSaveImporter,
                allowedContentTypes: [.zip],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    store.importSaveArchive(from: url, for: game)
                    snapshots = store.backupSnapshots(for: game)
                }
            }
            .task(id: "\(game.id)-\(game.customCoverFileName ?? "")-\(store.coverRevision)") {
                artwork = await CoverArtworkCache.shared.load(for: game, store: store)
                store.refreshInstalledFonts()
                snapshots = store.backupSnapshots(for: game)
            }
            .sheet(isPresented: $showCoverSearchSheet) {
                CoverSearchPickerSheet(initialQuery: game.title) { match in
                    if store.applyOnlineCover(match, for: game),
                       let latest = store.games.first(where: { $0.id == game.id }) {
                        game.customCoverFileName = latest.customCoverFileName
                        Task {
                            artwork = await CoverArtworkCache.shared.load(for: game, store: store)
                        }
                    }
                }
            }
            .sheet(isPresented: $showCompatibilityDoctor) {
                CompatibilityDoctorSheet(game: $game, store: store, runtimeError: nil)
            }
        }
    }

    private var detailHeroHeader: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return ZStack(alignment: .bottomLeading) {
            GamePosterArtworkView(game: game, image: artwork?.image)
                .frame(maxWidth: .infinity)
                .frame(height: 240)
                .overlay {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.45), .black.opacity(0.86)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.7)
                }

            VStack(alignment: .leading, spacing: 8) {
                Text(game.engineName)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.white.opacity(0.20), in: Capsule())

                Text(game.title)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                if let onLaunch {
                    Button {
                        LilaSHaptics.medium()
                        store.updateGame(game)
                        onLaunch(game)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill")
                            Text("开始游玩")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .lilasGlassCapsule(tint: artwork?.dominantColor ?? LilaSTheme.lilac, interactive: true)
                    }
                    .buttonStyle(ScalePressButtonStyle())
                    .padding(.top, 2)
                }
            }
            .padding(18)
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
    }

    private func detailSectionCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            content()
                .padding(16)
                // [Codex 2026-12-14] 原 cardFill + hairline，随系统切换原生玻璃和材质回退。
                .frame(maxWidth: .infinity, alignment: .leading)
                .lilasGlassCard(cornerRadius: 24)
        }
        .padding(.horizontal, 18)
    }

    private func infoRow(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(monospaced ? .caption.monospaced() : .subheadline.weight(.medium))
                .multilineTextAlignment(.trailing)
        }
    }

    private func formattedPlayDuration(_ totalSeconds: Int) -> String {
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        if hours > 0 {
            return "\(hours) 小时 \(minutes) 分钟"
        }
        return "\(max(1, minutes)) 分钟"
    }
}

// MARK: - Online Cover Search & Visual Candidate Picker Sheet

private struct CoverSearchPickerSheet: View {
    let initialQuery: String
    let onPicked: (OnlineCoverMatch) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appLanguage) private var lang

    @State private var queryText: String
    @State private var candidates: [OnlineCoverCandidate] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var downloadingCandidateID: String? = nil
    @State private var errorHint: String? = nil
    @State private var activeSearchTask: Task<Void, Never>? = nil

    private let gridColumns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
    ]

    init(initialQuery: String, onPicked: @escaping (OnlineCoverMatch) -> Void) {
        self.initialQuery = initialQuery
        self.onPicked = onPicked
        self._queryText = State(initialValue: CoverMetadataService.sanitizeSearchQuery(initialQuery))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackdropView(accentColor: LilaSTheme.lilac)

                VStack(spacing: 14) {
                    searchBar
                        .padding(.horizontal, 18)
                        .padding(.top, 6)

                    if let errorHint {
                        Text(errorHint)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 20)
                    }

                    if isSearching && candidates.isEmpty {
                        VStack(spacing: 12) {
                            ProgressView()
                                .controlSize(.regular)
                                .tint(LilaSTheme.lilac)
                            Text(lang.t("正在从 Bangumi / VNDB 搜索候选封面…"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if hasSearched && candidates.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "photo.badge.exclamationmark")
                                .font(.system(size: 36))
                                .foregroundStyle(.secondary.opacity(0.75))
                            Text(lang.t("未找到匹配的封面"))
                                .font(.headline)
                            Text(lang.t("可以尝试改用日文原名、英文名或简短关键词重新搜索。"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 36)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVGrid(columns: gridColumns, spacing: 14) {
                                ForEach(candidates) { candidate in
                                    candidateCard(candidate)
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.top, 2)
                            .padding(.bottom, 28)
                        }
                        .lilasSoftScrollEdges()
                    }
                }
            }
            .navigationTitle(lang.t("选择在线封面"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang.t("关闭")) { dismiss() }
                }
            }
            .onAppear {
                if !hasSearched {
                    triggerSearch()
                }
            }
            .onDisappear {
                activeSearchTask?.cancel()
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                TextField(lang.t("输入日文 / 英文 / 中文作品名"), text: $queryText)
                    .font(.subheadline)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .submitLabel(.search)
                    .onSubmit { triggerSearch() }
                if !queryText.isEmpty {
                    Button {
                        queryText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .lilasGlassCard(cornerRadius: 16)

            Button {
                LilaSHaptics.light()
                triggerSearch()
            } label: {
                Text(lang.t("搜索"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(LilaSTheme.lilac, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(ScalePressButtonStyle(pressedScale: 0.95))
            .disabled(isSearching || queryText.trimmingCharacters(in: .whitespacesAndNewlines).count < 2)
        }
    }

    private func candidateCard(_ candidate: OnlineCoverCandidate) -> some View {
        let isDownloading = (downloadingCandidateID == candidate.id)
        let cardShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button {
            guard downloadingCandidateID == nil else { return }
            LilaSHaptics.light()
            downloadingCandidateID = candidate.id
            errorHint = nil
            Task {
                if let match = await CoverMetadataService.downloadCover(for: candidate) {
                    LilaSHaptics.medium()
                    onPicked(match)
                    dismiss()
                } else {
                    errorHint = lang.t("该封面下载失败，请尝试选择其他候选。")
                }
                downloadingCandidateID = nil
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.06)
                        .aspectRatio(0.75, contentMode: .fit)
                        .overlay {
                            if let url = URL(string: candidate.thumbnailURL) {
                                AsyncImage(url: url, transaction: Transaction(animation: .easeInOut(duration: 0.2))) { phase in
                                    switch phase {
                                    case .success(let img):
                                        img.resizable().scaledToFill()
                                    case .failure:
                                        Image(systemName: "photo")
                                            .font(.title3)
                                            .foregroundStyle(.tertiary)
                                    case .empty:
                                        ProgressView().controlSize(.small)
                                    @unknown default:
                                        EmptyView()
                                    }
                                }
                            }
                        }
                        .clipped()

                    Text(candidate.sourceName)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            candidate.sourceName == "VNDB"
                                ? Color(red: 0.44, green: 0.30, blue: 0.78).opacity(0.86)
                                : Color(red: 0.86, green: 0.34, blue: 0.56).opacity(0.86),
                            in: Capsule()
                        )
                        .padding(8)

                    if isDownloading {
                        Color.black.opacity(0.45)
                            .overlay {
                                ProgressView()
                                    .tint(.white)
                                    .controlSize(.regular)
                            }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if let sub = candidate.subtitle {
                        Text(sub)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 4)
            }
            .padding(8)
            .lilasGlassCard(cornerRadius: 18, interactive: true)
            .clipShape(cardShape)
        }
        .buttonStyle(ScalePressButtonStyle(pressedScale: 0.96))
        .disabled(downloadingCandidateID != nil)
    }

    private func triggerSearch() {
        let trimmed = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        activeSearchTask?.cancel()
        isSearching = true
        errorHint = nil
        activeSearchTask = Task {
            let results = await CoverMetadataService.searchCandidates(for: trimmed, limit: 12)
            guard !Task.isCancelled else { return }
            candidates = results
            hasSearched = true
            isSearching = false
        }
    }
}
