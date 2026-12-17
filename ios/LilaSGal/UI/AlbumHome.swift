// [Codex 2026-12-13] AriaS 专辑首页。盘面负责选片与详情，独立的启动键进入游戏。
import SwiftUI

struct AlbumHome: View {
    @ObservedObject var store: GameLibraryStore
    let onPlay: (GameItem) -> Void
    let onDetail: (GameItem) -> Void
    let onFolder: () -> Void
    let onZip: () -> Void
    let onCollection: () -> Void
    let onSettings: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selected: UUID?
    // [Codex 2026-12-14] 原 current 在 firstIndex 内反复扫库。一次定位，预读左右相邻封面。
    @State private var covers: [UUID: LoadedArtwork] = [:]
    @State private var lastStep = 1

    private var index: Int {
        let id = selected ?? store.featuredGame?.id
        return store.games.firstIndex { $0.id == id } ?? 0
    }

    private var current: GameItem? { store.games.isEmpty ? nil : store.games[index] }
    private var hue: Color {
        guard let game = current else { return LilaSTheme.lilac }
        return covers[game.id]?.dominantColor ?? ProceduralPosterPalette.palette(for: game).accent
    }

    private var pages: [DiscPage] {
        let games = store.games
        guard !games.isEmpty else { return [] }
        let center = index
        let steps = games.count == 1 ? [0] : games.count == 2 ? [0, lastStep] : [0, -1, 1]
        return steps.map { step in
            let i = (center + step + games.count) % games.count
            return DiscPage(game: games[i], number: i + 1, step: step, art: covers[games[i].id])
        }
    }

    private var paper: Color {
        scheme == .dark ? Color(red: 0.066, green: 0.058, blue: 0.108) : Color(red: 0.978, green: 0.97, blue: 0.992)
    }

    var body: some View {
        GeometryReader { geo in
            // [Codex 2026-12-14] 原单列固定渐变见 af34c51。横向分盘与控制台，纵向留足换盘手势区。
            let h = geo.size.height
            let wide = geo.size.width >= 740 && !typeSize.isAccessibilitySize
            let w = min(geo.size.width, wide ? 1160 : 650)
            let d = wide ? min(w * 0.46, max(230, (h - 92) * 0.85)) : min(w * 0.87, max(202, h * 0.44))
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) {
                    header.padding(.top, 8)
                    let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 12))
                    layout {
                        AlbumStage(pages: pages, diameter: d, hue: hue, onTap: tapDisc, onStep: move)
                            .frame(maxWidth: .infinity).clipped()
                        VStack(spacing: 18) {
                            if let game = current {
                                info(game)
                                rail
                            } else { empty }
                        }
                        .frame(maxWidth: wide ? w * 0.46 : .infinity)
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(width: w)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, minHeight: h)
            }
            .scrollBounceBehavior(.basedOnSize)
            .refreshable { scan() }
            .background {
                ZStack {
                    paper
                    if let id = current?.id, let image = covers[id]?.image {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: geo.size.width, height: h).clipped()
                            .blur(radius: 38).opacity(scheme == .dark ? 0.42 : 0.52)
                            .id(id).transition(.opacity)
                    }
                    LinearGradient(colors: [paper.opacity(0.6), hue.opacity(0.24), paper.opacity(0.88)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    RadialGradient(colors: [.pink.opacity(0.24), .clear],
                                   center: UnitPoint(x: 1, y: 0.68), startRadius: 1, endRadius: w * 0.74)
                }.ignoresSafeArea()
            }
        }
        .onAppear {
            if selected == nil { selected = store.featuredGame?.id }
        }
        .onChange(of: store.games.map(\.id)) { _, ids in
            if !ids.contains(where: { $0 == selected }) { selected = store.featuredGame?.id }
        }
        .task(id: pages.map { "\($0.id)|\($0.game.coverRelPath)|\($0.game.customCoverFileName ?? "")|\(store.coverRevision)" }) {
            let window = pages
            let ids = Set(window.map(\.id))
            covers = covers.filter { ids.contains($0.key) }
            for page in window {
                let art = await CoverArtworkCache.shared.load(for: page.game, store: store)
                guard !Task.isCancelled else { return }
                covers[page.id] = art
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("AriaS").font(.system(size: 33, weight: .semibold, design: .serif)).italic().tracking(-1.4)
                Text("by LilaS").font(.system(size: 13, weight: .medium, design: .serif)).italic().foregroundStyle(.primary.opacity(0.72))
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                Menu {
                    importOptions
                    Divider()
                    Button(action: scan) { Label(lang.t("重新扫描"), systemImage: "arrow.clockwise") }
                } label: {
                    Image(systemName: "plus").frame(width: 46, height: 44)
                }.accessibilityLabel(lang.t("导入与扫描"))
                Divider().frame(height: 17)
                Button(action: onSettings) {
                    Image(systemName: "slider.horizontal.3").frame(width: 46, height: 44)
                }.accessibilityLabel(lang.t("设置"))
            }
            .font(.system(size: 18, weight: .medium))
            .tint(.primary)
            .padding(.horizontal, 3)
            .lilasGlassCapsule(interactive: false)
        }.padding(.horizontal, 23)
    }

    private func info(_ game: GameItem) -> some View {
        // [Codex 2026-12-14] 原三枚并排按钮见 af34c51。播放与曲目合成一块玻璃，搜索归入收藏。
        HStack(spacing: 12) {
            Button { onDetail(game) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(format: "DISC %02d", index + 1) + "   /   " + game.engineId.uppercased())
                        .font(.caption2.monospaced().weight(.semibold)).tracking(1.25).foregroundStyle(.secondary)
                    HStack(spacing: 5) {
                        Text(game.title).font(.system(.title2, design: .serif, weight: .bold))
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2).minimumScaleFactor(0.76)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                    }
                    if let date = game.lastPlayedAt {
                        Text(date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)) + " · " + playTime(game.playSeconds))
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text(lang.t("尚未游玩")).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.accessibilityLabel(game.title + "，详情与封面").accessibilityIdentifier("album.detail")
            Button { onPlay(game) } label: {
                Image(systemName: "play.fill").font(.system(size: 26)).padding(.leading, 4)
                    .frame(width: 68, height: 68).foregroundStyle(.white)
                    .background(LinearGradient(colors: [hue, .indigo], startPoint: .topLeading,
                                               endPoint: .bottomTrailing), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.58), lineWidth: 1))
                    .shadow(color: hue.opacity(0.4), radius: 9, y: 5)
            }.accessibilityLabel(game.lastPlayedAt == nil ? lang.t("开始游戏") : lang.t("继续游玩"))
        }
        .buttonStyle(ScalePressButtonStyle(pressedScale: 0.94))
        .padding(20)
        .lilasGlassCard(cornerRadius: 34)
        .padding(.horizontal, 18)
    }

    private var rail: some View {
        let activeID = current?.id
        return VStack(spacing: 0) {
            Button(action: onCollection) {
                HStack(spacing: 7) {
                    Text(lang.t("我的收藏")).font(.headline)
                    Text("\(store.games.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "magnifyingglass").font(.subheadline)
                    Text(lang.t("搜索与管理")).font(.subheadline)
                    Image(systemName: "chevron.right").font(.caption2.bold())
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.horizontal, 12)
            .accessibilityIdentifier("album.collection")
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 13) {
                        ForEach(store.games) { item in
                            Button { select(item) } label: {
                                AlbumTile(game: item, store: store, active: activeID == item.id)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(item.title)
                            .accessibilityAddTraits(activeID == item.id ? .isSelected : [])
                            .id(item.id)
                        }
                    }.padding(.horizontal, 15)
                }.frame(height: 76)
                .onChange(of: current?.id, initial: true) { old, id in
                    if let id {
                        withAnimation(old == nil || reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                            reader.scrollTo(id, anchor: .center)
                        }
                    }
                }
            }
        }
        .padding(.bottom, 7)
        .padding(.top, 2)
        // 原整条 .lilasGlassCard(cornerRadius: 29)，改作单张唱片选中环。
        .padding(.horizontal, 14)
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Text(lang.t("收藏第一张光盘")).font(.title.bold())
            Text(lang.t("从文件夹或 ZIP 导入游戏，封面会印在盘上。"))
                .multilineTextAlignment(.center).font(.subheadline).foregroundStyle(.secondary)
            Menu { importOptions } label: {
                Label(lang.t("导入游戏"), systemImage: "plus").font(.headline)
                    .padding(.horizontal, 38).frame(minHeight: 52).foregroundStyle(.white)
                    .lilasGlassCapsule(tint: Color(red: 0.32, green: 0.235, blue: 0.64))
            }.padding(.top, 12)
            Text(lang.t("也可以放入「文件 → AriaS → Games」后下拉刷新"))
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(.horizontal, 20)
    }

    @ViewBuilder private var importOptions: some View {
        Button(action: onFolder) { Label(lang.t("选择文件夹 · 原地游玩"), systemImage: "folder.badge.plus") }
        Button(action: onZip) { Label(lang.t("导入 ZIP 并解压"), systemImage: "doc.zipper") }
    }

    private func playTime(_ seconds: Int) -> String {
        let minutes = max(0, seconds / 60)
        if minutes == 0 { return lang.t("不足 1 分钟") }
        switch lang.resolved {
        case .en:
            return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
        case .ja:
            return minutes >= 60 ? "\(minutes / 60)時間 \(minutes % 60)分" : "\(minutes)分"
        case .zhHans, .system:
            return minutes >= 60 ? "已玩 \(minutes / 60) 小时 \(minutes % 60) 分钟" : "已玩 \(minutes) 分钟"
        }
    }

    private func tapDisc() {
        if let game = current { onDetail(game) } else { onFolder() }
    }

    private func select(_ game: GameItem) {
        guard let target = store.games.firstIndex(where: { $0.id == game.id }) else { return }
        let delta = target - index
        guard delta != 0 else { return }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.34)) {
            move(delta)
        }
    }

    private func move(_ delta: Int) {
        let count = store.games.count
        guard count > 1, delta != 0 else { return }
        let target = store.games[(index + delta + count) % count]
        LilaSHaptics.selection()
        lastStep = delta > 0 ? -1 : 1
        if let cached = CoverArtworkCache.shared.cached(for: target.id) { covers[target.id] = cached }
        selected = target.id
    }

    private func scan() {
        store.refreshManagedDocumentsGames()
        store.refreshInstalledFonts()
        store.showToast("已重新扫描游戏和字体")
    }
}

private struct AlbumTile: View {
    let game: GameItem
    @ObservedObject var store: GameLibraryStore
    let active: Bool
    @State private var image: UIImage?

    var body: some View {
        let shape = Circle()
        let palette = ProceduralPosterPalette.palette(for: game)
        AlbumPrint(image: image, tint: palette.accent, seed: Int(game.id.uuid.0))
            .frame(width: 64, height: 64)
            .overlay(alignment: .center) {
                if image == nil {
                    Text(game.title).font(.caption.bold()).foregroundStyle(.white)
                        .lineLimit(2).minimumScaleFactor(0.75).truncationMode(.middle)
                        .multilineTextAlignment(.center).shadow(radius: 3).padding(7)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.45), lineWidth: 0.7))
            .overlay(shape.inset(by: -3).strokeBorder(.primary.opacity(active ? 0.78 : 0), lineWidth: 1.6))
            .shadow(color: .black.opacity(0.18), radius: 4, y: 4)
            .scaleEffect(active ? 1 : 0.84)
            .task(id: "\(game.id)-\(game.coverRelPath)-\(store.coverRevision)") {
                let result = await CoverArtworkCache.shared.load(for: game, store: store)
                if !Task.isCancelled { image = result.image }
            }
    }
}

// [Codex 2026-12-14] 拖动只更新盘面。按游戏 ID 跟踪相邻盘，松手后从当前位置继续吸附。
private struct DiscPage: Identifiable {
    let game: GameItem
    let number: Int
    let step: Int
    let art: LoadedArtwork?
    var id: UUID { game.id }
}

private struct AlbumStage: View {
    let pages: [DiscPage]
    let diameter: CGFloat
    let hue: Color
    let onTap: () -> Void
    let onStep: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pull: CGFloat = 0

    var body: some View {
        let d = diameter
        let travel = d * 0.94
        let progress = reduceMotion || pages.count < 2 ? 0 : min(1, max(-1, pull / travel))
        ZStack {
            // [Codex 2026-12-14] 原虚线和星点改为半透明唱盘托架，反光角度跟手。
            Circle().fill(.ultraThinMaterial)
                .overlay(Circle().strokeBorder(.white.opacity(0.46), lineWidth: 1))
                .frame(width: d * 1.075, height: d * 1.075)
                .shadow(color: .black.opacity(0.14), radius: d * 0.041, y: d * 0.042)
            if pages.isEmpty {
                AlbumDisc(image: nil, tint: hue, number: 0, seed: 0)
                    .frame(width: d, height: d)
            }
            ForEach(pages) { page in
                let otherSide = pages.count == 2 && page.step != 0 && progress != 0
                let step = otherSide ? (progress < 0 ? 1 : -1) : page.step
                let x = CGFloat(step) + progress
                let depth = min(1, abs(x))
                let tint = page.art?.dominantColor ?? ProceduralPosterPalette.palette(for: page.game).accent
                AlbumDisc(image: page.art?.image, tint: tint, number: page.number, seed: Int(page.id.uuid.0))
                    .frame(width: d, height: d)
                    .drawingGroup()
                    .overlay {
                        Circle().fill(AngularGradient(colors: [.clear, .white.opacity(0.26), .clear,
                            .clear, .clear, .white.opacity(0.16), .clear, .clear, .clear], center: .center))
                            .mask(Annulus(inner: 0.106))
                            .rotationEffect(.degrees(-88 - Double(progress) * 85))
                    }
                    .shadow(color: .black.opacity(0.3), radius: d * 0.02, y: d * 0.02)
                    .rotationEffect(.degrees(reduceMotion ? 0 : Double(x) * 32))
                    .rotation3DEffect(.degrees(reduceMotion ? 0 : Double(x) * -24), axis: (0, 1, 0), perspective: 0.55)
                    .scaleEffect(reduceMotion ? 1 : 1 - depth * 0.22)
                    .offset(x: reduceMotion ? 0 : x * travel, y: reduceMotion ? 0 : depth * d * 0.08)
                    .opacity(1 - Double(depth * depth))
                    .transition(.opacity)
            }
            AlbumTouchSurface(pull: $pull, onTap: onTap, onRelease: { velocity in
                let projected = pull + velocity * 0.14
                let change = abs(projected) > d * 0.23 && pages.count > 1
                withAnimation(reduceMotion ? nil : .spring(duration: 0.42, bounce: 0.13)) {
                    pull = 0
                    if change { onStep(projected < 0 ? 1 : -1) }
                }
            })
            .frame(width: d, height: d)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(pages.first.map { $0.game.title + "，详情与封面" } ?? "选择游戏文件夹")
            .accessibilityIdentifier("album.disc")
            .accessibilityAction { onTap() }
            .accessibilityAdjustableAction { direction in onStep(direction == .increment ? 1 : -1) }
        }
        .frame(height: d * 1.14)
    }
}

// [Codex 2026-12-13] 与纵向滚动同时识别，只消费横向平移。手势区域固定，避免跟随盘面造成触摸目标漂移。
private struct AlbumTouchSurface: UIViewRepresentable {
    @Binding var pull: CGFloat
    var onTap: () -> Void
    var onRelease: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let handler = context.coordinator
        let drag = UIPanGestureRecognizer(target: handler, action: #selector(Coordinator.drag(_:)))
        drag.delegate = handler
        view.addGestureRecognizer(drag)
        view.addGestureRecognizer(UITapGestureRecognizer(target: handler, action: #selector(Coordinator.tap)))
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) { context.coordinator.surface = self }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var surface: AlbumTouchSurface
        init(_ surface: AlbumTouchSurface) { self.surface = surface }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc func tap() { surface.onTap() }

        @objc func drag(_ sender: UIPanGestureRecognizer) {
            let x = sender.translation(in: sender.view).x
            switch sender.state {
            case .began, .changed: surface.pull = x
            case .ended:
                surface.pull = x
                surface.onRelease(sender.velocity(in: sender.view).x)
            default:
                withAnimation(.smooth(duration: 0.22)) { surface.pull = 0 }
            }
        }
    }
}
