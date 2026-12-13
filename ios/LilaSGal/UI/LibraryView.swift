import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum LibraryLayoutMode: String {
    case grid
    case list
}

struct LibraryView: View {
    @ObservedObject var store: GameLibraryStore
    @Environment(\.colorScheme) private var colorScheme

    // [Muse 2026-12-11] 换 key（原 lilas.libraryLayout）：CD 原型默认网格 CD 架，旧持久化的列表模式不带过来
    @AppStorage("lilas.libraryLayout.cd") private var layoutRaw: String = LibraryLayoutMode.grid.rawValue
    @State private var showFolderImporter = false
    @State private var showZipImporter = false
    @State private var selectedGameForDetail: GameItem?
    @State private var activeGameForPlay: GameItem?
    // [Codex 2026-12-13] 等列表关闭再展示详情，避免同时呈现两个 sheet。
    @State private var showSettings = false
    @State private var showCollection = false
    @State private var pendingPlay: GameItem?
    @State private var pendingDetail: GameItem?
    @State private var searchText = ""
    @State private var selectedEngineFilter: String = "all"
    @State private var heroSelectionID: UUID?
    // [Muse 2026-12-11] 新增：CD 架选中态；原因：Yi 拍板 A+B 原型，点盘盒只选中/滑出盘面，
    // 启动与详情走明确按钮，防误触启动（UI 审查 P0-1）。heroSelectionID 复用为唱机当前盘。
    @State private var selectedShelfGameID: UUID?
    @State private var ambientColor: Color = LilaSTheme.lilac
    @State private var emptyStagePulse = false

    @Namespace private var filterNamespace

    private var layoutMode: LibraryLayoutMode {
        LibraryLayoutMode(rawValue: layoutRaw) ?? .grid
    }

    private let gridColumns = [
        GridItem(.adaptive(minimum: 156, maximum: 210), spacing: 16)
    ]

    private var heroGames: [GameItem] {
        Array(store.sortedGamesForCarousel.prefix(5))
    }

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
                // [Codex 2026-12-13] 一本可翻动的 CD 专辑，空库也可直接导入。旧版视图与调用保留。
                /*
                AmbientBackdropView(accentColor: ambientColor)

                if store.games.isEmpty {
                    immersiveEmptyStage
                } else {
                    immersiveLibraryScroll
                }

                */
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
            // [Codex 2026-12-13] 旧工具栏、搜索和布局选择改由首页与收藏抽屉承接。
            /*
            .navigationTitle(store.games.isEmpty ? "" : "游戏库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "搜索标题或引擎")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        LilaSHaptics.light()
                        store.refreshManagedDocumentsGames()
                        store.refreshInstalledFonts()
                        store.showToast("已重新扫描「文件 → AriaS」目录") // [Muse 2026-12-13] 原 LilaSGal，改名 AriaS（文件 App 里容器名随显示名）
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("重新扫描目录")
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !store.games.isEmpty {
                        Button {
                            LilaSHaptics.selection()
                            withAnimation(LilaSMotion.fluid) {
                                layoutRaw = (layoutMode == .grid)
                                    ? LibraryLayoutMode.list.rawValue
                                    : LibraryLayoutMode.grid.rawValue
                            }
                        } label: {
                            Image(systemName: layoutMode == .grid ? "list.bullet" : "square.grid.2x2")
                        }
                        .accessibilityLabel("切换视图布局")
                    }

                    Menu {
                        Button {
                            LilaSHaptics.light()
                            showFolderImporter = true
                        } label: {
                            Label("原地选择游戏目录（不复制省空间）", systemImage: "folder.badge.plus")
                        }
                        Button {
                            LilaSHaptics.light()
                            showZipImporter = true
                        } label: {
                            Label("导入中文 ZIP 压缩包并自动解压", systemImage: "doc.zipper")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("导入游戏")
                }
            }
            */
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
            .sheet(item: $selectedGameForDetail) { item in
                GameDetailSheet(game: item, store: store) { gameToPlay in
                    selectedGameForDetail = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        activeGameForPlay = gameToPlay
                    }
                }
            }
            .orientationLockedFullScreenCover(item: $activeGameForPlay) { item in
                // [Muse 2026-12-11] 原文：peek(key: "\(item.id)|\(item.title)")；原因：keep 的 key 已去掉 title、只用 game.id，这里不改就永远 peek 不到。
                // PlayerContainerView(game: item, store: store, adoptedSession: GameSessionKeeper.shared.peek(key: "\(item.id)|\(item.title)"))
                PlayerContainerView(game: item, store: store, adoptedSession: GameSessionKeeper.shared.peek(key: "\(item.id)"))
            }
            .onAppear {
                if heroSelectionID == nil {
                    heroSelectionID = heroGames.first?.id
                }
                syncAmbientColorWithHero()
                if LaunchDiagnostics.consumePreviousCrashSummary() != nil {
                    store.showToast("检测到上次启动异常中断，可在「设置 → 诊断日志」查看并复制原因")
                }
                #if targetEnvironment(simulator)
                if activeGameForPlay == nil,
                   let autoTitle = ProcessInfo.processInfo.environment["LILAS_SIM_AUTO_GAME"],
                   !autoTitle.isEmpty {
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
            .onChange(of: heroSelectionID) { _, _ in
                syncAmbientColorWithHero()
            }
            .onChange(of: store.games.count) { _, _ in
                if !heroGames.contains(where: { $0.id == heroSelectionID }) {
                    heroSelectionID = heroGames.first?.id
                }
                if !availableEngineFilters.contains(where: { $0.id == selectedEngineFilter }) {
                    selectedEngineFilter = "all"
                }
                syncAmbientColorWithHero()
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

    // MARK: - Immersive Cinema Library Scroll

    private var immersiveLibraryScroll: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                // [Muse 2026-12-11] 原文：cinemaHeroSection（Neon 全幅影院 Hero 轮播，430pt）；
                // 原因：Yi 拍板 A+B 混合原型，顶部改唱机（最近游玩的盘在转），Hero 结构保留在下方未删、随时可切回。
                // if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !heroGames.isEmpty {
                //     cinemaHeroSection
                // } else {
                if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !heroGames.isEmpty {
                    cdTurntableSection
                } else {
                    Spacer().frame(height: 8)
                }

                // Engine Filter Capsules
                if availableEngineFilters.count > 2 {
                    engineFilterBar
                }

                // Section Header
                HStack(alignment: .firstTextBaseline) {
                    Text(selectedEngineFilter == "all" ? "全部收藏" : currentFilterTitle)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                    Text("\(filteredGames.count)")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(LilaSTheme.cardFill(for: colorScheme), in: Capsule())
                    Spacer()
                }
                .padding(.horizontal, 18)

                // Shelf Grid or Editorial List
                if filteredGames.isEmpty {
                    noFilterMatchView
                        .padding(.horizontal, 18)
                } else if layoutMode == .grid {
                    // [Muse 2026-12-11] 原文：LazyVGrid + CinemaPosterCard（点卡直接启动，详情只能长按）；
                    // 原因：Yi 拍板 A+B 原型，下方改 CD 架 jewel case 陈列；点盒选中滑出盘面，
                    // 启动/详情走选中后的明确玻璃按钮（防误触，UI 审查 P0-1）。CinemaPosterCard 保留未删。
                    // LazyVGrid(columns: gridColumns, spacing: 20) {
                    //     ForEach(filteredGames) { game in
                    //         CinemaPosterCard(game: game, store: store,
                    //                          onPlay: { launch(game) }, onDetail: { openDetail(game) })
                    //     }
                    // }
                    cdShelfGrid
                        .padding(.horizontal, 18)
                        .animation(LilaSMotion.fluid, value: filteredGames.map(\.id))
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredGames) { game in
                            EditorialGameRow(
                                game: game,
                                store: store,
                                onPlay: { launch(game) },
                                onDetail: { openDetail(game) }
                            )
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                    }
                    .padding(.horizontal, 18)
                    .animation(LilaSMotion.fluid, value: filteredGames.map(\.id))
                }

                // [Muse 2026-12-11] 原文：Spacer().frame(height: 44)；原因：悬浮 Tab 栏遮住底部一排标题
                // （UI 审查 P0-2，截图实证），底部留白加到 120。
                Spacer().frame(height: 120)
            }
        }
        .ignoresSafeArea(edges: .top)
        .lilasSoftScrollEdges()
        .refreshable {
            LilaSHaptics.light()
            store.refreshManagedDocumentsGames()
        }
    }

    private var currentFilterTitle: String {
        availableEngineFilters.first(where: { $0.id == selectedEngineFilter })?.name ?? "全部收藏"
    }

    // MARK: - [Muse 2026-12-11] CD Turntable + Shelf (A+B prototype, Yi approved)

    /// 顶部唱机：左右滑切换最近游玩的盘，点播放钮启动，点省略号进详情。
    private var cdTurntableSection: some View {
        TabView(selection: Binding(
            get: { heroSelectionID ?? heroGames.first?.id ?? UUID() },
            set: { newID in
                withAnimation(LilaSMotion.fluid) { heroSelectionID = newID }
            }
        )) {
            ForEach(heroGames) { game in
                CDTurntableSlide(
                    game: game,
                    store: store,
                    onPlay: { launch(game) },
                    onDetail: { openDetail(game) },
                    onColorLoaded: { color in
                        if heroSelectionID == game.id || heroSelectionID == nil {
                            withAnimation(.easeInOut(duration: 0.7)) { ambientColor = color }
                        }
                    }
                )
                .tag(game.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never)) // [Muse 2026-12-11] 分页点会压住播放钮，隐藏
        .frame(height: 512)
    }

    /// 下方 CD 架：jewel case 网格；点盒选中滑出盘面，下方出现明确的启动/详情玻璃按钮。
    private var cdShelfGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 148, maximum: 200), spacing: 18)], spacing: 26) {
            ForEach(filteredGames) { game in
                CDShelfCell(
                    game: game,
                    store: store,
                    isSelected: selectedShelfGameID == game.id,
                    onSelect: {
                        LilaSHaptics.selection()
                        withAnimation(LilaSMotion.cinematic) {
                            selectedShelfGameID = (selectedShelfGameID == game.id) ? nil : game.id
                        }
                    },
                    onPlay: { launch(game) },
                    onDetail: { openDetail(game) }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }
    }

    // MARK: - Full-Bleed Apple TV Hero Carousel

    private var cinemaHeroSection: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: Binding(
                get: { heroSelectionID ?? heroGames.first?.id ?? UUID() },
                set: { newID in
                    withAnimation(LilaSMotion.fluid) {
                        heroSelectionID = newID
                    }
                }
            )) {
                ForEach(heroGames) { game in
                    CinemaHeroSlide(
                        game: game,
                        store: store,
                        hasMultipleSlides: heroGames.count > 1,
                        onPlay: { launch(game) },
                        onDetail: { openDetail(game) },
                        onColorLoaded: { color in
                            if heroSelectionID == game.id || heroSelectionID == nil {
                                withAnimation(.easeInOut(duration: 0.7)) {
                                    ambientColor = color
                                }
                            }
                        }
                    )
                    .tag(game.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: heroGames.count > 1 ? .automatic : .never))
            .frame(height: 430)
            .visualEffect { content, proxy in
                let minY = proxy.frame(in: .scrollView(axis: .vertical)).minY
                let pullScale = minY > 0 ? 1.0 + min(minY / 520.0, 0.08) : 1.0
                return content.scaleEffect(pullScale, anchor: .bottom)
            }
        }
    }

    // MARK: - Morphing Engine Filter Bar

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

    // MARK: - Immersive Empty State Showcase (First-Launch Stage)

    private var immersiveEmptyStage: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 28) {
                Spacer().frame(height: 54)

                // Floating fanned editorial book-cover illustration
                ZStack {
                    emptyStageMockPoster(
                        colors: [Color(red: 0.46, green: 0.22, blue: 0.42), Color(red: 0.14, green: 0.08, blue: 0.18)],
                        glyph: "桜",
                        tag: "KRKR"
                    )
                    .rotationEffect(.degrees(emptyStagePulse ? -11 : -8))
                    .offset(x: -54, y: emptyStagePulse ? 10 : 16)
                    .opacity(0.88)

                    emptyStageMockPoster(
                        colors: [Color(red: 0.13, green: 0.28, blue: 0.46), Color(red: 0.06, green: 0.10, blue: 0.20)],
                        glyph: "蒼",
                        tag: "SIGLUS"
                    )
                    .rotationEffect(.degrees(emptyStagePulse ? 11 : 8))
                    .offset(x: 54, y: emptyStagePulse ? 12 : 18)
                    .opacity(0.88)

                    emptyStageMockPoster(
                        colors: [Color(red: 0.30, green: 0.19, blue: 0.58), Color(red: 0.10, green: 0.08, blue: 0.22)],
                        glyph: "紫",
                        tag: "LILAS"
                    )
                    .offset(y: emptyStagePulse ? -6 : 2)
                    .shadow(color: LilaSTheme.lilac.opacity(colorScheme == .dark ? 0.42 : 0.26), radius: 24, x: 0, y: 14)
                }
                .frame(height: 196)
                .onAppear {
                    withAnimation(.easeInOut(duration: 3.6).repeatForever(autoreverses: true)) {
                        emptyStagePulse = true
                    }
                }

                // Editorial Welcome Title
                VStack(spacing: 10) {
                    Text("AriaS") // [Muse 2026-12-13] 原 LilaSGal；Yi 拍板 AriaS 为主名、LilaS 品牌衬托
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .tracking(-0.5)

                    Text("私人视觉小说影院书架")
                        .font(.system(size: 16, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)

                    // [Muse 2026-12-11] 原文：「自动识别 23 种引擎」；原因：23 是探测规则数、内置可玩 6 个引擎，
                    // 文案与事实不符（UI 审查事实错误项）。
                    Text("支持从系统「文件」原地直玩不占双倍空间，或直接导入汉化 ZIP，内置 6 个引擎自动识别。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 310)
                        .padding(.top, 2)
                }

                // Primary Liquid Glass Action Pills
                LilaSGlassGroup(spacing: 12) {
                    VStack(spacing: 12) {
                        Button {
                            LilaSHaptics.medium()
                            showFolderImporter = true
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "folder.badge.plus")
                                    .font(.system(size: 16, weight: .semibold))
                                Text("原地选择游戏目录")
                                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: 270)
                            .padding(.vertical, 15)
                            .lilasGlassCapsule(tint: LilaSTheme.lilac, interactive: true)
                        }
                        .buttonStyle(ScalePressButtonStyle())

                        Button {
                            LilaSHaptics.light()
                            showZipImporter = true
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "doc.zipper")
                                    .font(.system(size: 15, weight: .semibold))
                                Text("导入中文 ZIP 自动解压")
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                            }
                            .foregroundStyle(.primary)
                            .frame(maxWidth: 270)
                            .padding(.vertical, 14)
                            .lilasGlassCapsule(tint: nil, interactive: true)
                        }
                        .buttonStyle(ScalePressButtonStyle())
                    }
                }

                // Refined Quick-Start Glass Card
                VStack(alignment: .leading, spacing: 14) {
                    quickTipRow(
                        icon: "folder.fill",
                        tint: LilaSTheme.lilac,
                        title: "文件 App 直通目录",
                        subtitle: "把游戏拖入「我的 iPhone → AriaS → Games」下拉即可识别" // [Muse 2026-12-13] 原 LilaSGal，改名 AriaS
                    )
                    Divider().opacity(0.35)
                    quickTipRow(
                        icon: "cpu.fill",
                        tint: .teal,
                        title: "Rust 核心极速探测",
                        subtitle: "二进制魔数识别引擎、自动匹配中文 GBK / Shift-JIS 编码"
                    )
                    Divider().opacity(0.35)
                    quickTipRow(
                        icon: "hand.tap.fill",
                        tint: .pink,
                        title: "极简全屏多指手势",
                        subtitle: "单指推进 · 双指右键与滚轮 · 三指呼出控制菜单"
                    )
                }
                .padding(18)
                .lilasGlassCard(cornerRadius: 24)
                .padding(.horizontal, 20)
                .padding(.top, 4)

                Spacer().frame(height: 36)
            }
            .frame(maxWidth: .infinity)
        }
        .lilasSoftScrollEdges()
    }

    private func emptyStageMockPoster(colors: [Color], glyph: String, tag: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(glyph)
                .font(.system(size: 56, weight: .ultraLight, design: .serif))
                .foregroundStyle(.white.opacity(0.22))
                .offset(x: 12, y: -6)
            VStack(alignment: .leading) {
                Spacer()
                Text(tag)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .tracking(1.4)
                    .foregroundStyle(.white.opacity(0.82))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .frame(width: 110, height: 150)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(.white.opacity(0.28), lineWidth: 0.7)
        }
    }

    private func quickTipRow(icon: String, tint: Color, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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

    private func syncAmbientColorWithHero() {
        guard let target = heroGames.first(where: { $0.id == heroSelectionID }) ?? heroGames.first else {
            ambientColor = LilaSTheme.lilac
            return
        }
        if let cached = CoverArtworkCache.shared.cached(for: target.id) {
            ambientColor = cached.dominantColor
        } else {
            ambientColor = CoverArtworkCache.shared.fallbackColor(for: target)
        }
    }
}

// MARK: - Cinema Hero Slide

private struct CinemaHeroSlide: View {
    let game: GameItem
    @ObservedObject var store: GameLibraryStore
    let hasMultipleSlides: Bool
    let onPlay: () -> Void
    let onDetail: () -> Void
    let onColorLoaded: (Color) -> Void

    @State private var artwork: LoadedArtwork?

    private var recencyBadge: String {
        if let played = game.lastPlayedAt {
            let rel = RelativeDateTimeFormatter()
            rel.unitsStyle = .short
            rel.locale = Locale(identifier: "zh_CN")
            return "最近游玩 · \(rel.localizedString(for: played, relativeTo: Date()))"
        }
        return "新收录 · \(game.importMode.badgeText)"
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // Full-bleed poster image / artbook backdrop locked strictly to the Hero container frame
            GamePosterArtworkView(game: game, image: artwork?.image, compact: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    // Subtle top scrim for floating status bar & glass buttons
                    LinearGradient(
                        colors: [.black.opacity(0.45), .clear],
                        startPoint: .top,
                        endPoint: .center
                    )
                }
                .overlay {
                    // Cinema bottom scrim blending smoothly behind title & action buttons
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.22),
                            .init(color: .black.opacity(0.52), location: 0.58),
                            .init(color: .black.opacity(0.90), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }

            // Editorial foreground typography & Liquid Glass CTA
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(game.engineName)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.white.opacity(0.20), in: Capsule())

                    Text(recencyBadge)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.84))
                }

                Text(game.title)
                    .font(.system(size: 27, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.45), radius: 8, x: 0, y: 3)

                LilaSGlassGroup(spacing: 10) {
                    HStack(spacing: 10) {
                        Button(action: onPlay) {
                            HStack(spacing: 8) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 14, weight: .bold))
                                Text(game.lastPlayedAt == nil ? "开始游玩" : "继续游玩")
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                            .lilasGlassCapsule(tint: artwork?.dominantColor ?? LilaSTheme.lilac, interactive: true)
                        }
                        .buttonStyle(ScalePressButtonStyle())

                        Button(action: onDetail) {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .lilasGlassCapsule(tint: nil, interactive: true)
                        }
                        .buttonStyle(ScalePressButtonStyle())

                        Spacer()
                    }
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, hasMultipleSlides ? 42 : 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .task(id: "\(game.id)-\(game.coverRelPath)-\(game.customCoverFileName ?? "")-\(store.coverRevision)") {
            let loaded = await CoverArtworkCache.shared.load(for: game, store: store)
            artwork = loaded
            onColorLoaded(loaded.dominantColor)
        }
    }
}

// MARK: - Cinema 3:4 Poster Grid Card

private struct CinemaPosterCard: View {
    let game: GameItem
    @ObservedObject var store: GameLibraryStore
    let onPlay: () -> Void
    let onDetail: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var artwork: LoadedArtwork?

    private let cornerRadius: CGFloat = 18

    var body: some View {
        Button(action: onPlay) {
            VStack(alignment: .leading, spacing: 9) {
                let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

                ZStack(alignment: .topLeading) {
                    GamePosterArtworkView(game: game, image: artwork?.image)
                        .aspectRatio(3.0 / 4.0, contentMode: .fill)
                        .clipShape(shape)
                        .overlay {
                            shape.strokeBorder(
                                LinearGradient(
                                    colors: [.white.opacity(colorScheme == .dark ? 0.24 : 0.55), .white.opacity(0.05)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.7
                            )
                        }
                        .shadow(
                            color: (artwork?.dominantColor ?? .black).opacity(colorScheme == .dark ? 0.28 : 0.16),
                            radius: 12,
                            x: 0,
                            y: 7
                        )

                    // Compact glass engine badge
                    Text(game.engineName)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.45), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.5)
                        }
                        .padding(9)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(game.title)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 5) {
                        Text(game.importMode.badgeText)
                        Text("·")
                        Text(game.encoding.rawValue.uppercased())
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 2)
            }
        }
        .buttonStyle(ScalePressButtonStyle(pressedScale: 0.96))
        .contextMenu {
            Button(action: onPlay) {
                Label("启动游戏", systemImage: "play.fill")
            }
            Button(action: onDetail) {
                Label("详情与汉化设置", systemImage: "slider.horizontal.3")
            }
            Button {
                Task {
                    await store.fetchOnlineCover(for: game)
                }
            } label: {
                Label("在线匹配封面", systemImage: "photo.badge.arrow.down")
            }
            Button {
                store.backupSaves(for: game)
            } label: {
                Label("备份存档快照", systemImage: "externaldrive.badge.plus")
            }
            Divider()
            Button(role: .destructive) {
                store.removeGame(game, deleteManagedFiles: false)
            } label: {
                Label("仅从列表移除", systemImage: "trash")
            }
        }
        .task(id: "\(game.id)-\(game.coverRelPath)-\(game.customCoverFileName ?? "")-\(store.coverRevision)") {
            artwork = await CoverArtworkCache.shared.load(for: game, store: store)
        }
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

// MARK: - [Muse 2026-12-11] CD Turntable Slide / Shelf Cell (A+B prototype)

private struct CDTurntableSlide: View {
    let game: GameItem
    @ObservedObject var store: GameLibraryStore
    let onPlay: () -> Void
    let onDetail: () -> Void
    let onColorLoaded: (Color) -> Void
    @State private var artwork: LoadedArtwork?

    var body: some View {
        CDTurntableView(
            game: game,
            image: artwork?.image,
            accent: artwork?.dominantColor ?? LilaSTheme.lilac,
            isPlaying: false,
            onPlay: onPlay,
            onDetail: onDetail
        )
        .task(id: "\(game.id)-\(game.coverRelPath)-\(game.customCoverFileName ?? "")-\(store.coverRevision)") {
            let loaded = await CoverArtworkCache.shared.load(for: game, store: store)
            artwork = loaded
            onColorLoaded(loaded.dominantColor)
        }
    }
}

private struct CDShelfCell: View {
    let game: GameItem
    @ObservedObject var store: GameLibraryStore
    let isSelected: Bool
    let onSelect: () -> Void
    let onPlay: () -> Void
    let onDetail: () -> Void
    @State private var artwork: LoadedArtwork?

    var body: some View {
        VStack(spacing: 8) {
            Button(action: onSelect) {
                CDJewelCaseView(
                    game: game,
                    image: artwork?.image,
                    isSelected: isSelected,
                    accent: artwork?.dominantColor ?? LilaSTheme.lilac
                )
            }
            .buttonStyle(ScalePressButtonStyle(pressedScale: 0.97))
            .accessibilityLabel("\(game.title)，\(game.engineName)，点选查看")

            Text(game.title)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            if isSelected {
                // [Muse 2026-12-11] 选中后明确入口：启动 / 详情（Liquid Glass 操作层，docs §4.1）
                LilaSGlassGroup(spacing: 8) {
                    HStack(spacing: 8) {
                        Button(action: onPlay) {
                            HStack(spacing: 5) {
                                Image(systemName: "play.fill").font(.system(size: 11, weight: .bold))
                                Text("启动").font(.system(size: 13, weight: .semibold, design: .rounded))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .lilasGlassCapsule(tint: artwork?.dominantColor ?? LilaSTheme.lilac, interactive: true)
                        }
                        .buttonStyle(ScalePressButtonStyle())
                        Button(action: onDetail) {
                            Text("详情").font(.system(size: 13, weight: .semibold, design: .rounded))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .lilasGlassCapsule(tint: nil, interactive: true)
                        }
                        .buttonStyle(ScalePressButtonStyle())
                        Spacer()
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                HStack(spacing: 5) {
                    Text(game.engineName)
                    Text("·")
                    Text(game.importMode.badgeText)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .contextMenu {
            Button(action: onPlay) { Label("启动游戏", systemImage: "play.fill") }
            Button(action: onDetail) { Label("详情与汉化设置", systemImage: "slider.horizontal.3") }
            Button { Task { await store.fetchOnlineCover(for: game) } } label: {
                Label("在线匹配封面", systemImage: "photo.badge.arrow.down")
            }
            Button { store.backupSaves(for: game) } label: {
                Label("备份存档快照", systemImage: "externaldrive.badge.plus")
            }
            Divider()
            Button(role: .destructive) {
                store.removeGame(game, deleteManagedFiles: false)
            } label: { Label("仅从列表移除", systemImage: "trash") }
        }
        .task(id: "\(game.id)-\(game.coverRelPath)-\(game.customCoverFileName ?? "")-\(store.coverRevision)") {
            artwork = await CoverArtworkCache.shared.load(for: game, store: store)
        }
    }
}
