import SwiftUI
import UIKit
import UniformTypeIdentifiers

// [Codex 2026-12-14] 清理无入口的 Hero、唱机、CD 架与配套缓存。旧实现见 593eeae。
struct LibraryView: View {
    @ObservedObject var store: GameLibraryStore
    @State private var showFolderImporter = false
    @State private var showZipImporter = false
    @State private var selectedGameForDetail: GameItem?
    @State private var activeGameForPlay: GameItem?
    // [Codex 2026-12-13] 等列表关闭再展示详情，避免同时呈现两个 sheet。
    #if targetEnvironment(simulator)
    // [Codex 2026-12-14] 限自动启动每次冷启一次，避免回库 onAppear 重开测试游戏。
    @State private var didAutoLaunch = false
    #endif
    @State private var showSettings = false
    @State private var showCollection = false
    @State private var pendingPlay: GameItem?
    @State private var pendingDetail: GameItem?
    @State private var searchText = ""
    @State private var selectedEngineFilter: String = "all"
    @Namespace private var filterNamespace

    private var availableEngineFilters: [(id: String, name: String, count: Int)] {
        var counts: [String: (name: String, count: Int)] = [:]
        for g in store.games {
            if let existing = counts[g.engineId] {
                counts[g.engineId] = (existing.name, existing.count + 1)
            } else {
                counts[g.engineId] = (g.engineName, 1)
            }
        }
        var items: [(String, String, Int)] = [("all", "全部", store.games.count)]
        let sorted = counts
            .map { (id: $0.key, name: $0.value.name, count: $0.value.count) }
            .sorted { $0.count > $1.count }
        items.append(contentsOf: sorted)
        return items
    }

    private var filteredGames: [GameItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.games.filter { game in
            let matchesEngine = (selectedEngineFilter == "all") || (game.engineId == selectedEngineFilter)
            guard matchesEngine else { return false }
            if query.isEmpty { return true }
            return game.title.localizedCaseInsensitiveContains(query)
                || game.engineName.localizedCaseInsensitiveContains(query)
                || game.engineId.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                AlbumHome(store: store, onPlay: launch, onDetail: openDetail,
                          onFolder: { showFolderImporter = true }, onZip: { showZipImporter = true },
                          onCollection: { showCollection = true }, onSettings: { showSettings = true })
                // Floating Liquid Glass Toast Notification
                if let banner = store.statusBanner {
                    floatingToast(banner)
                        .padding(.top, 10)
                        .padding(.horizontal, 18)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(30)
                }

                // Busy ZIP Extraction Modal
                if store.isBusy {
                    busyExtractionOverlay
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                        .zIndex(40)
                }
            }
            .animation(LilaSMotion.fluid, value: store.statusBanner)
            .animation(LilaSMotion.snappy, value: store.isBusy)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSettings) {
                SettingsView(store: store)
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showCollection, onDismiss: {
                if let item = pendingPlay {
                    pendingPlay = nil
                    launch(item)
                } else if let item = pendingDetail {
                    pendingDetail = nil
                    openDetail(item)
                }
            }) {
                collectionSheet
            }
            .fileImporter(
                isPresented: $showFolderImporter,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    store.importFolderInPlace(url)
                }
            }
            .fileImporter(
                isPresented: $showZipImporter,
                allowedContentTypes: [.zip],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    store.importZipArchive(url)
                }
            }
            // [Codex 2026-12-14] 原 asyncAfter(0.25) 猜测详情页关闭时间，改用完成回调。
            .sheet(item: $selectedGameForDetail, onDismiss: {
                if let game = pendingPlay {
                    pendingPlay = nil
                    launch(game)
                }
            }) { item in
                GameDetailSheet(game: item, store: store) { gameToPlay in
                    pendingPlay = gameToPlay
                    selectedGameForDetail = nil
                }
            }
            .orientationLockedFullScreenCover(item: $activeGameForPlay) { item in
                // [Muse 2026-12-11] 原文：peek(key: "\(item.id)|\(item.title)")；原因：keep 的 key 已去掉 title、只用 game.id，这里不改就永远 peek 不到。
                // PlayerContainerView(game: item, store: store, adoptedSession: GameSessionKeeper.shared.peek(key: "\(item.id)|\(item.title)"))
                PlayerContainerView(game: item, store: store, adoptedSession: GameSessionKeeper.shared.peek(key: "\(item.id)"))
            }
            .onAppear {
                if LaunchDiagnostics.consumePreviousCrashSummary() != nil {
                    store.showToast("检测到上次启动异常中断，可在「设置 → 诊断日志」查看并复制原因")
                }
                #if targetEnvironment(simulator)
                if !didAutoLaunch, activeGameForPlay == nil,
                   let autoTitle = ProcessInfo.processInfo.environment["LILAS_SIM_AUTO_GAME"],
                   !autoTitle.isEmpty {
                    didAutoLaunch = true
                    store.refreshManagedDocumentsGames()
                    let target = store.games.first(where: { $0.title.localizedCaseInsensitiveContains(autoTitle) })
                        ?? store.games.first
                    if let target {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            if activeGameForPlay == nil {
                                activeGameForPlay = target
                            }
                        }
                    }
                }
                #endif
            }
            .onChange(of: store.games.map(\.engineId)) { _, _ in
                if !availableEngineFilters.contains(where: { $0.id == selectedEngineFilter }) {
                    selectedEngineFilter = "all"
                }
            }
        }
    }

    // [Codex 2026-12-13] 所有游戏可搜索、按引擎筛选；列表选择与启动分开。
    private var collectionSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    if availableEngineFilters.count > 2 { engineFilterBar }
                    if filteredGames.isEmpty { noFilterMatchView }
                    ForEach(filteredGames) { game in
                        EditorialGameRow(game: game, store: store, onPlay: {
                            pendingPlay = game
                            showCollection = false
                        }, onDetail: {
                            pendingDetail = game
                            showCollection = false
                        })
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.vertical)
            }
            .refreshable { store.refreshManagedDocumentsGames() }
            .navigationTitle("全部收藏")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索标题或引擎")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showCollection = false }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private var engineFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LilaSGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(availableEngineFilters, id: \.id) { item in
                        let isSelected = (selectedEngineFilter == item.id)
                        Button {
                            LilaSHaptics.selection()
                            withAnimation(LilaSMotion.snappy) {
                                selectedEngineFilter = item.id
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(item.name)
                                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium, design: .rounded))
                                Text("\(item.count)")
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .opacity(isSelected ? 0.92 : 0.62)
                            }
                            .foregroundStyle(isSelected ? .white : .primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .lilasGlassCapsule(
                                tint: isSelected ? LilaSTheme.lilac : nil,
                                interactive: true
                            )
                            .lilasGlassID("filter-\(item.id)", in: filterNamespace)
                        }
                        .buttonStyle(ScalePressButtonStyle(pressedScale: 0.95))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 2)
            }
        }
    }

    private var noFilterMatchView: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("没有匹配的作品")
                .font(.headline)
            Text("试试清空关键词，或切回「全部」引擎查看。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .lilasGlassCard(cornerRadius: 22)
    }

    private func floatingToast(_ text: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "sparkles")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LilaSTheme.lilacBright)
            Text(text)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .lineLimit(2)
            Button {
                withAnimation(LilaSMotion.snappy) {
                    store.statusBanner = nil
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .lilasGlassCapsule(tint: nil, interactive: true)
    }

    private var busyExtractionOverlay: some View {
        ZStack {
            Color.black.opacity(0.42).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                    .tint(LilaSTheme.lilacBright)
                Text("正在解压并识别引擎…")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Text("支持 GBK / Shift-JIS 中文文件名防乱码")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .lilasGlassCard(cornerRadius: 26)
        }
    }

    // MARK: - Helpers

    private func launch(_ game: GameItem) {
        LilaSHaptics.medium()
        activeGameForPlay = game
    }

    private func openDetail(_ game: GameItem) {
        LilaSHaptics.light()
        selectedGameForDetail = game
    }

}

// MARK: - Editorial List Row

private struct EditorialGameRow: View {
    let game: GameItem
    @ObservedObject var store: GameLibraryStore
    let onPlay: () -> Void
    let onDetail: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var artwork: LoadedArtwork?

    var body: some View {
        // [Codex 2026-12-13] 原 Button(action: onDetail) { HStack(spacing: 14) { 嵌套了播放按钮，拆为同级操作。
        HStack(spacing: 14) {
            Button(action: onDetail) {
                HStack(spacing: 14) {
                    let thumbShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                    GamePosterArtworkView(game: game, image: artwork?.image, compact: true)
                        .frame(width: 58, height: 76)
                        .clipShape(thumbShape)
                        .overlay {
                            thumbShape.strokeBorder(.white.opacity(0.22), lineWidth: 0.6)
                        }

                    VStack(alignment: .leading, spacing: 5) {
                        Text(game.title)
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            Text(game.engineName)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(LilaSTheme.lilac)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(LilaSTheme.lilac.opacity(0.14), in: Capsule())

                            Text(game.encoding.rawValue.uppercased())
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        Text("\(game.importMode.badgeText) · \(game.renderMode.label)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)

            Button(action: onPlay) {
                Image(systemName: "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44) // [Codex 2026-12-13] 原 38 × 38，扩大触控区。
                    .lilasGlassCapsule(tint: artwork?.dominantColor ?? LilaSTheme.lilac, interactive: true)
            }
            .buttonStyle(ScalePressButtonStyle(pressedScale: 0.90))
            .accessibilityLabel("启动" + game.title)
        } // [Codex 2026-12-13] 原内层闭合改作行容器闭合。
            .padding(12)
            .background(
                LilaSTheme.cardFill(for: colorScheme),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(LilaSTheme.hairline(for: colorScheme), lineWidth: 0.6)
            }
        // [Codex 2026-12-13] 原 } .buttonStyle(ScalePressButtonStyle(pressedScale: 0.98)) 已随按钮上移。
        .task(id: "\(game.id)-\(game.coverRelPath)-\(game.customCoverFileName ?? "")-\(store.coverRevision)") {
            artwork = await CoverArtworkCache.shared.load(for: game, store: store)
        }
    }
}
