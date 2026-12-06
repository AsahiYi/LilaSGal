import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LibraryView: View {
    @ObservedObject var store: GameLibraryStore
    @State private var showFolderImporter = false
    @State private var showZipImporter = false
    @State private var selectedGameForDetail: GameItem?
    @State private var activeGameForPlay: GameItem?
    @State private var searchText = ""

    private let columns = [
        GridItem(.adaptive(minimum: 158, maximum: 220), spacing: 16)
    ]

    private var filteredGames: [GameItem] {
        guard !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return store.games
        }
        return store.games.filter {
            $0.title.localizedCaseInsensitiveContains(searchText)
                || $0.engineName.localizedCaseInsensitiveContains(searchText)
                || $0.engineId.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.games.isEmpty {
                    emptyStateView
                } else {
                    ScrollView {
                        if let banner = store.statusBanner {
                            statusBannerView(banner)
                                .padding(.horizontal)
                                .padding(.top, 8)
                        }
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(filteredGames) { game in
                                GameCardView(game: game, store: store)
                                    .onTapGesture {
                                        activeGameForPlay = game
                                    }
                                    .contextMenu {
                                        Button {
                                            activeGameForPlay = game
                                        } label: {
                                            Label("启动游戏", systemImage: "play.fill")
                                        }
                                        Button {
                                            selectedGameForDetail = game
                                        } label: {
                                            Label("引擎与中文编码设置", systemImage: "slider.horizontal.3")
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
                            }
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 12)
                    }
                    .refreshable {
                        store.refreshManagedDocumentsGames()
                    }
                }
            }
            .navigationTitle("LilaSGal")
            .searchable(text: $searchText, prompt: "搜索标题或引擎")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        store.refreshManagedDocumentsGames()
                        store.statusBanner = "已重新扫描「文件 → LilaSGal → Games」目录"
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showFolderImporter = true
                        } label: {
                            Label("原地选择游戏目录（不复制省空间）", systemImage: "folder.badge.plus")
                        }
                        Button {
                            showZipImporter = true
                        } label: {
                            Label("导入 ZIP 压缩包并自动解压", systemImage: "doc.zipper")
                        }
                    } label: {
                        Label("导入", systemImage: "plus")
                    }
                }
            }
            .overlay {
                if store.isBusy {
                    ZStack {
                        Color.black.opacity(0.35).ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView()
                                .controlSize(.large)
                            Text("正在解压并识别引擎…")
                                .font(.subheadline.weight(.medium))
                        }
                        .padding(24)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                    }
                }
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
                GameDetailSheet(game: item, store: store)
            }
            .fullScreenCover(item: $activeGameForPlay) { item in
                PlayerContainerView(game: item, store: store)
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 18) {
            Image(systemName: "books.vertical.fill")
                .font(.system(size: 52))
                .foregroundStyle(.tint)

            Text("还没有导入 Galgame")
                .font(.title3.weight(.semibold))

            Text("支持从系统「文件」原地直玩（省一半手机空间），或直接导入中文汉化 ZIP 自动解压识别。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)

            HStack(spacing: 12) {
                Button {
                    showFolderImporter = true
                } label: {
                    Label("原地选目录", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    showZipImporter = true
                } label: {
                    Label("导入 ZIP", systemImage: "doc.zipper")
                }
                .buttonStyle(.bordered)
            }

            if let banner = store.statusBanner {
                statusBannerView(banner)
                    .padding(.top, 8)
            }
        }
        .padding(28)
    }

    private func statusBannerView(_ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.tint)
            Text(text)
                .font(.footnote)
                .lineLimit(2)
            Spacer()
            Button {
                store.statusBanner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct GameCardView: View {
    let game: GameItem
    @ObservedObject var store: GameLibraryStore
    @State private var coverImage: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 14)
                    .fill(
                        LinearGradient(
                            colors: [.indigo.opacity(0.45), .purple.opacity(0.28)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                    .overlay {
                        if let img = coverImage {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "sparkles.rectangle.stack")
                                    .font(.title)
                                    .foregroundStyle(.white.opacity(0.85))
                                Text(game.engineId.uppercased())
                                    .font(.caption2.weight(.bold).monospaced())
                                    .foregroundStyle(.white.opacity(0.75))
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                Text(game.engineName)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(8)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(game.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Text(game.importMode.badgeText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(game.encoding.rawValue.uppercased())
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .task(id: game.coverRelPath) {
            await loadCoverIfPresent()
        }
    }

    private func loadCoverIfPresent() async {
        guard !game.coverRelPath.isEmpty,
              let resolved = store.resolveGameURL(for: game) else {
            return
        }
        defer { resolved.stopScope() }
        let fileURL = resolved.url.appendingPathComponent(game.coverRelPath)
        if let data = try? Data(contentsOf: fileURL), let image = UIImage(data: data) {
            coverImage = image
        }
    }
}
