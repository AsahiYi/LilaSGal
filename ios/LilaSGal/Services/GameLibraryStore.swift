import Foundation
import SwiftUI

struct SaveSnapshotInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let url: URL
    let createdAt: Date
    let sizeBytes: Int64

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

@MainActor
final class GameLibraryStore: ObservableObject {
    @Published var games: [GameItem] = []
    // [Muse 2026-12-11] 原文：@Published var defaultEncoding: TextEncodingOption = .gbk
    // 原因：默认编码只存在内存里，重启后丢失；加 didSet 持久化到 UserDefaults
    // （key lilas.defaultEncoding，与 lilas.defaultFontFileName 风格一致），init() 里读回。
    // 未编译验证（Swift 在 Linux 上编不了），等真机测试。
    @Published var defaultEncoding: TextEncodingOption = .gbk {
        didSet {
            UserDefaults.standard.set(defaultEncoding.rawValue, forKey: "lilas.defaultEncoding")
        }
    }
    @Published var defaultFontFileName: String? = nil
    @Published var installedFonts: [InstalledFontInfo] = []
    @Published var statusBanner: String?
    @Published var isBusy: Bool = false
    @Published var coverRevision: Int = 0

    private let fm = FileManager.default
    private var bannerDismissTask: Task<Void, Never>?
    private var attemptedAutoCoverIDs: Set<UUID> = []

    var featuredGame: GameItem? {
        games.max { lhs, rhs in
            let lDate = lhs.lastPlayedAt ?? lhs.addedAt
            let rDate = rhs.lastPlayedAt ?? rhs.addedAt
            return lDate < rDate
        }
    }

    // [Codex 2026-12-14] 移除旧 Hero 专用排序，首页仅需 featuredGame。
    func showToast(_ message: String) {
        bannerDismissTask?.cancel()
        withAnimation(LilaSMotion.snappy) {
            statusBanner = message
        }
        bannerDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_800_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(LilaSMotion.snappy) {
                    if self?.statusBanner == message {
                        self?.statusBanner = nil
                    }
                }
            }
        }
    }

    var documentsGamesDir: URL {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Games", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var saveBackupsRootDir: URL {
        let appSup = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSup.appendingPathComponent("LilaSGal/SaveBackups", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var coversDir: URL {
        let appSup = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSup.appendingPathComponent("LilaSGal/Covers", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var fontsDir: URL {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Fonts", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var catalogFileURL: URL {
        let appSup = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSup.appendingPathComponent("LilaSGal", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("library.json")
    }

    init() {
        _ = documentsGamesDir
        _ = fontsDir
        _ = coversDir
        defaultFontFileName = UserDefaults.standard.string(forKey: "lilas.defaultFontFileName")
        // [Muse 2026-12-11] 新增：启动时读回持久化的默认编码；存过非法值时保持默认 .gbk
        if let raw = UserDefaults.standard.string(forKey: "lilas.defaultEncoding"),
           let saved = TextEncodingOption(rawValue: raw) {
            defaultEncoding = saved
        }
        loadCatalog()
        // [Codex 2026-12-13] 迁移旧目录缓存，保留用户封面与存档文件。随后照常重新探测。
        var removedPreview = false
        for index in games.indices where games[index].coverRelPath.lowercased().hasPrefix("savedata/") {
            games[index].coverRelPath = ""
            removedPreview = true
        }
        if removedPreview { saveCatalog() }
        refreshManagedDocumentsGames()
        refreshInstalledFonts()
        for item in games where item.coverRelPath.isEmpty && item.customCoverFileName == nil {
            fetchOnlineCoverIfNeeded(for: item)
        }
    }

    func resolvedCustomCoverURL(for game: GameItem) -> URL? {
        guard let fileName = game.customCoverFileName, !fileName.isEmpty else { return nil }
        let url = coversDir.appendingPathComponent(fileName)
        return fm.fileExists(atPath: url.path) ? url : nil
    }

    func fetchOnlineCoverIfNeeded(for game: GameItem) {
        guard game.coverRelPath.isEmpty,
              game.customCoverFileName == nil,
              !attemptedAutoCoverIDs.contains(game.id) else {
            return
        }
        attemptedAutoCoverIDs.insert(game.id)
        Task { [weak self] in
            guard let self else { return }
            _ = await self.fetchOnlineCover(for: game, silent: true)
        }
    }

    @discardableResult
    func fetchOnlineCover(for game: GameItem, queryOverride: String? = nil, silent: Bool = false) async -> Bool {
        let searchTitle = (queryOverride ?? game.title).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !searchTitle.isEmpty else {
            if !silent { showToast("请先填写作品名称再匹配封面") }
            return false
        }
        guard let match = await CoverMetadataService.fetchBestCover(for: searchTitle) else {
            if !silent { showToast("暂未在 Bangumi / VNDB 找到「\(searchTitle)」的封面，可尝试修改显示名称或从相册自选") }
            return false
        }
        // [Codex 2026-12-13] 联网期间用户可能已手选封面或移除游戏，迟到的自动匹配不覆盖新选择。
        guard let current = games.first(where: { $0.id == game.id }),
              !silent || (current.customCoverFileName == nil && current.coverRelPath.isEmpty && current.title == game.title)
        else { return false }
        let ok = persistNormalizedCoverJPEG(match.imageData, for: game.id)
        if ok && !silent {
            showToast("已从 \(match.sourceName) 匹配封面：\(match.matchedTitle)")
        }
        return ok
    }

    @discardableResult
    func applyOnlineCover(_ match: OnlineCoverMatch, for game: GameItem) -> Bool {
        let ok = persistNormalizedCoverJPEG(match.imageData, for: game.id)
        if ok {
            showToast("已从 \(match.sourceName) 更新封面：\(match.matchedTitle)")
        }
        return ok
    }

    @discardableResult
    func saveCustomCoverImageData(_ rawData: Data, for game: GameItem) -> Bool {
        guard let jpeg = CoverMetadataService.normalizeCoverJPEG(from: rawData) else {
            showToast("所选图片无法解码，请换一张图片重试")
            return false
        }
        let ok = persistNormalizedCoverJPEG(jpeg, for: game.id)
        if ok {
            showToast("已更新自定义封面：\(game.title)")
        }
        return ok
    }

    func clearCustomCover(for game: GameItem) {
        guard let idx = games.firstIndex(where: { $0.id == game.id }) else { return }
        if let fileName = games[idx].customCoverFileName {
            try? fm.removeItem(at: coversDir.appendingPathComponent(fileName))
        }
        games[idx].customCoverFileName = nil
        saveCatalog()
        CoverArtworkCache.shared.invalidate(for: game.id)
        coverRevision += 1
        showToast("已清除自定义封面")
    }

    private func persistNormalizedCoverJPEG(_ jpegData: Data, for gameId: UUID) -> Bool {
        let fileName = "\(gameId.uuidString).jpg"
        let dst = coversDir.appendingPathComponent(fileName)
        do {
            try jpegData.write(to: dst, options: .atomic)
        } catch {
            return false
        }
        if let idx = games.firstIndex(where: { $0.id == gameId }) {
            games[idx].customCoverFileName = fileName
            saveCatalog()
        }
        CoverArtworkCache.shared.invalidate(for: gameId)
        coverRevision += 1
        return true
    }

    func refreshInstalledFonts() {
        let exts: Set<String> = ["ttf", "otf", "ttc"]
        guard let urls = try? fm.contentsOfDirectory(
            at: fontsDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            installedFonts = []
            return
        }
        let valid = urls
            .filter { exts.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
        installedFonts = valid.map { FontRegistryHelper.inspectAndRegister(url: $0) }
    }

    func setDefaultFont(_ fileName: String?) {
        defaultFontFileName = fileName
        if let fileName {
            UserDefaults.standard.set(fileName, forKey: "lilas.defaultFontFileName")
        } else {
            UserDefaults.standard.removeObject(forKey: "lilas.defaultFontFileName")
        }
    }

    func markPlayed(_ game: GameItem) {
        if let idx = games.firstIndex(where: { $0.id == game.id }) {
            games[idx].lastPlayedAt = Date()
            saveCatalog()
        }
    }

    func recordPlayDuration(_ seconds: Int, for game: GameItem) {
        guard seconds > 0 else { return }
        if let idx = games.firstIndex(where: { $0.id == game.id }) {
            games[idx].playSeconds += seconds
            games[idx].lastPlayedAt = Date()
            saveCatalog()
        }
    }

    func resolvedFontPath(for game: GameItem) -> String? {
        let preferred = game.customFontFileName ?? defaultFontFileName
        guard let fileName = preferred, !fileName.isEmpty else { return nil }
        let url = fontsDir.appendingPathComponent(fileName)
        return fm.fileExists(atPath: url.path) ? url.path : nil
    }

    func backupSnapshots(for item: GameItem) -> [SaveSnapshotInfo] {
        let dir = saveBackupsRootDir.appendingPathComponent(item.id.uuidString, isDirectory: true)
        guard let children = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return children.compactMap { url -> SaveSnapshotInfo? in
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .creationDateKey])
            guard vals?.isDirectory == true else { return nil }
            let created = vals?.creationDate ?? Date()
            let size = directorySize(at: url)
            return SaveSnapshotInfo(
                id: url.lastPathComponent,
                name: url.lastPathComponent,
                url: url,
                createdAt: created,
                sizeBytes: size
            )
        }
        .sorted { $0.name > $1.name }
    }

    // [Codex 2026-12-14] 原两处 resolved.url.appendingPathComponent("savedata") 误指向 CMVS 游戏包。
    private func resolveSaveDirectory(for item: GameItem) -> (url: URL, stopScope: () -> Void)? {
        if item.engineId == "cmvs" {
            guard let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
            return (support.appendingPathComponent("AriaS/CMVS/\(item.id.uuidString)", isDirectory: true), {})
        }
        guard let root = resolveGameURL(for: item) else { return nil }
        return (root.url.appendingPathComponent("savedata", isDirectory: true), root.stopScope)
    }

    func restoreSaveSnapshot(_ snapshot: SaveSnapshotInfo, for item: GameItem) {
        guard let resolved = resolveSaveDirectory(for: item) else {
            showToast("无法访问存档目录，请检查授权。")
            return
        }
        defer { resolved.stopScope() }
        let saveDir = resolved.url
        let rc = LilaSCoreBridge.restoreSaveDir(from: snapshot.url, to: saveDir)
        showToast(rc == 0 ? "已恢复存档快照（\(snapshot.name)）" : "恢复存档失败（错误码 \(rc)）")
    }

    private func directorySize(at url: URL) -> Int64 {
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    func loadCatalog() {
        guard let data = try? Data(contentsOf: catalogFileURL) else { return }
        if let decoded = try? JSONDecoder().decode([GameItem].self, from: data) {
            games = decoded
        }
    }

    func saveCatalog() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(games) {
            try? data.write(to: catalogFileURL, options: .atomic)
        }
    }

    /// Scans `我的 iPhone/iPad -> LilaSGal -> Games` for any folders copied via Files app.
    /// Automatically prunes deleted/renamed stale entries, drills up to 3 levels into wrapper
    /// folders (e.g. `Games/天使纷扰/天使纷扰全CG版/*.xp3`), and re-detects previously unknown entries.
    func refreshManagedDocumentsGames() {
        var changed = false

        // 1. Prune stale managed entries whose directories were deleted or renamed on disk.
        let originalCount = games.count
        var removedItems: [GameItem] = []
        games.removeAll { item in
            guard item.importMode == .managedDocuments else { return false }
            let dirURL = documentsGamesDir.appendingPathComponent(item.storedPath, isDirectory: true)
            var isDir: ObjCBool = false
            let exists = fm.fileExists(atPath: dirURL.path, isDirectory: &isDir) && isDir.boolValue
            if !exists {
                removedItems.append(item)
                return true
            }
            return false
        }
        if games.count != originalCount {
            changed = true
            for removed in removedItems {
                if let coverFile = removed.customCoverFileName {
                    try? fm.removeItem(at: coversDir.appendingPathComponent(coverFile))
                }
                CoverArtworkCache.shared.invalidate(for: removed.id)
            }
        }

        guard let children = try? fm.contentsOfDirectory(
            at: documentsGamesDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            if changed { saveCatalog() }
            return
        }

        let basePathPrefix = documentsGamesDir.standardizedFileURL.path.hasSuffix("/")
            ? documentsGamesDir.standardizedFileURL.path
            : documentsGamesDir.standardizedFileURL.path + "/"

        for topURL in children {
            let isDir = (try? topURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }

            let topName = topURL.lastPathComponent
            let (effectiveDir, report) = detectGameWithNestedSearch(at: topURL, maxDepth: 3)
            let effectivePath = effectiveDir.standardizedFileURL.path
            let relPath = effectivePath.hasPrefix(basePathPrefix)
                ? String(effectivePath.dropFirst(basePathPrefix.count))
                : topName

            // If we already track this exact resolved path, refresh it if previously unknown or cover changed.
            if let idx = games.firstIndex(where: { $0.importMode == .managedDocuments && $0.storedPath == relPath }) {
                if (games[idx].engineId == "unknown" && report.engineId != "unknown")
                    || (games[idx].coverRelPath.isEmpty && !report.coverRelPath.isEmpty) {
                    applyDetectionReport(report, toIndex: idx)
                    changed = true
                }
                if games[idx].coverRelPath.isEmpty && games[idx].customCoverFileName == nil {
                    fetchOnlineCoverIfNeeded(for: games[idx])
                }
                continue
            }

            // If an earlier scan stored the outer wrapper folder as Unknown Engine, upgrade it in place.
            if relPath != topName,
               let outerIdx = games.firstIndex(where: { $0.importMode == .managedDocuments && $0.storedPath == topName }) {
                games[outerIdx].storedPath = relPath
                applyDetectionReport(report, toIndex: outerIdx)
                if games[outerIdx].coverRelPath.isEmpty && games[outerIdx].customCoverFileName == nil {
                    fetchOnlineCoverIfNeeded(for: games[outerIdx])
                }
                changed = true
                continue
            }

            let item = makeGameItem(from: report, mode: .managedDocuments, storedPath: relPath, relativeSubpath: nil, bookmark: nil)
            games.insert(item, at: 0)
            fetchOnlineCoverIfNeeded(for: item)
            changed = true
        }

        if changed {
            saveCatalog()
        }
    }

    /// Import Mode A: In-place folder authorization (no duplication, saves iPhone storage).
    func importFolderInPlace(_ folderURL: URL) {
        let scoped = folderURL.startAccessingSecurityScopedResource()
        defer {
            if scoped { folderURL.stopAccessingSecurityScopedResource() }
        }

        let bookmark = try? folderURL.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let (effectiveDir, report) = detectGameWithNestedSearch(at: folderURL, maxDepth: 3)
        let outerPath = folderURL.standardizedFileURL.path
        let innerPath = effectiveDir.standardizedFileURL.path
        let nestedSubpath: String? = {
            let prefix = outerPath.hasSuffix("/") ? outerPath : outerPath + "/"
            if innerPath.hasPrefix(prefix) {
                let sub = String(innerPath.dropFirst(prefix.count))
                return sub.isEmpty ? nil : sub
            }
            return nil
        }()

        if let idx = games.firstIndex(where: { existing in
            guard existing.importMode == .inPlaceBookmark else { return false }
            if let existingPath = resolvedBookmarkStandardizedPath(for: existing) {
                return existingPath == outerPath
            }
            return existing.storedPath == outerPath
        }) {
            games[idx].storedPath = outerPath
            games[idx].bookmarkData = bookmark
            games[idx].relativeSubpath = nestedSubpath
            applyDetectionReport(report, toIndex: idx)
            if games[idx].coverRelPath.isEmpty && games[idx].customCoverFileName == nil {
                fetchOnlineCoverIfNeeded(for: games[idx])
            }
            showToast("已刷新原地目录：\(games[idx].title)（\(report.engineName)）")
        } else {
            let item = makeGameItem(
                from: report,
                mode: .inPlaceBookmark,
                storedPath: outerPath,
                relativeSubpath: nestedSubpath,
                bookmark: bookmark
            )
            games.insert(item, at: 0)
            fetchOnlineCoverIfNeeded(for: item)
            showToast("已原地导入：\(item.title)（\(report.engineName)）")
        }
        saveCatalog()
    }

    private func resolvedBookmarkStandardizedPath(for item: GameItem) -> String? {
        guard let data = item.bookmarkData else { return nil }
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else {
            return nil
        }
        return url.standardizedFileURL.path
    }

    /// Import Mode B: Extract `.zip` archive directly into `Documents/Games/<ArchiveName>`.
    func importZipArchive(_ zipURL: URL) {
        isBusy = true
        let scoped = zipURL.startAccessingSecurityScopedResource()
        let baseName = zipURL.deletingPathExtension().lastPathComponent
        let targetDir = uniqueGameDirectory(named: baseName)

        Task {
            defer {
                if scoped { zipURL.stopAccessingSecurityScopedResource() }
                self.isBusy = false
            }
            do {
                let count = try await Task.detached(priority: .userInitiated) {
                    try ZipExtractor.extract(zipURL: zipURL, to: targetDir)
                }.value

                let flattened = resolveEffectiveGameRoot(in: targetDir)
                let (effectiveDir, report) = detectGameWithNestedSearch(at: flattened, maxDepth: 3)
                let basePrefix = documentsGamesDir.standardizedFileURL.path.hasSuffix("/")
                    ? documentsGamesDir.standardizedFileURL.path
                    : documentsGamesDir.standardizedFileURL.path + "/"
                let effPath = effectiveDir.standardizedFileURL.path
                let relPath = effPath.hasPrefix(basePrefix)
                    ? String(effPath.dropFirst(basePrefix.count))
                    : effectiveDir.lastPathComponent
                let item = makeGameItem(from: report, mode: .managedDocuments, storedPath: relPath, relativeSubpath: nil, bookmark: nil)
                games.insert(item, at: 0)
                saveCatalog()
                fetchOnlineCoverIfNeeded(for: item)
                showToast("解压完成（\(count) 个文件）：\(item.title) → \(report.engineName)")
            } catch {
                try? fm.removeItem(at: targetDir)
                showToast("解压失败：\(error.localizedDescription)")
            }
        }
    }

    func resolveGameURL(for item: GameItem) -> (url: URL, stopScope: () -> Void)? {
        switch item.importMode {
        case .managedDocuments:
            let url = documentsGamesDir.appendingPathComponent(item.storedPath, isDirectory: true)
            return fm.fileExists(atPath: url.path) ? (url, {}) : nil
        case .inPlaceBookmark:
            guard let data = item.bookmarkData else { return nil }
            var stale = false
            guard let baseURL = try? URL(
                resolvingBookmarkData: data,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) else {
                return nil
            }
            let accessed = baseURL.startAccessingSecurityScopedResource()
            // [Muse 2026-12-11] 新增：书签过期时刷新并存回（QK-REVIEW 服务层“书签 stale 未处理”，中）。
            // 原文：stale 读出后从未使用，过期书签一直沿用，目录移动/重命名后可能某天突然解不出来。
            // 修法：按 Apple 建议，stale 时用解出的 URL 重新生成 bookmark 数据并 updateGame 存回；
            // 生成失败（try? 为空）则保留旧数据不动，本次仍用解出的 URL 继续，不中断游玩。
            if stale {
                if let freshBookmark = try? baseURL.bookmarkData(
                    options: .minimalBookmark,
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                ) {
                    var refreshed = item
                    refreshed.bookmarkData = freshBookmark
                    updateGame(refreshed)
                }
            }
            let finalURL: URL
            if let sub = item.relativeSubpath, !sub.isEmpty {
                finalURL = baseURL.appendingPathComponent(sub, isDirectory: true)
            } else {
                finalURL = baseURL
            }
            return (finalURL, {
                if accessed { baseURL.stopAccessingSecurityScopedResource() }
            })
        }
    }

    func updateGame(_ updated: GameItem) {
        if let idx = games.firstIndex(where: { $0.id == updated.id }) {
            games[idx] = updated
            saveCatalog()
        }
    }

    func removeGame(_ item: GameItem, deleteManagedFiles: Bool) {
        if deleteManagedFiles, item.importMode == .managedDocuments {
            let url = documentsGamesDir.appendingPathComponent(item.storedPath, isDirectory: true)
            try? fm.removeItem(at: url)
        }
        if let coverFile = item.customCoverFileName {
            try? fm.removeItem(at: coversDir.appendingPathComponent(coverFile))
        }
        CoverArtworkCache.shared.invalidate(for: item.id)
        games.removeAll { $0.id == item.id }
        saveCatalog()
        showToast(deleteManagedFiles ? "已删除游戏与本地文件：\(item.title)" : "已从游戏库移除：\(item.title)")
    }

    func fixStartupTjs(for item: GameItem) {
        guard let resolved = resolveGameURL(for: item) else {
            showToast("无法访问游戏目录，请重新授权。")
            return
        }
        defer { resolved.stopScope() }
        let rc = LilaSCoreBridge.ensureStartupTjs(at: resolved.url)
        switch rc {
        case 0:
            var copy = item
            copy.needsStartupTjs = false
            updateGame(copy)
            showToast("已自动补全 startup.tjs：\(item.title)")
        case -6:
            showToast("目录中已存在 startup.tjs，未覆盖原文件。")
        default:
            showToast("写入 startup.tjs 失败（错误码 \(rc)），请确认目录可写。")
        }
    }

    func backupSaves(for item: GameItem) {
        guard let resolved = resolveSaveDirectory(for: item) else {
            showToast("无法访问存档目录，请检查授权。")
            return
        }
        defer { resolved.stopScope() }
        let saveDir = resolved.url
        guard fm.fileExists(atPath: saveDir.path) else {
            showToast("还没有可备份的存档。")
            return
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let dst = saveBackupsRootDir
            .appendingPathComponent(item.id.uuidString, isDirectory: true)
            .appendingPathComponent(stamp, isDirectory: true)

        let rc = LilaSCoreBridge.backupSaveDir(from: saveDir, to: dst)
        showToast(rc == 0 ? "存档快照已备份（\(stamp)）" : "存档备份失败（错误码 \(rc)）")
    }

    /// Packs either a specific backup snapshot or the game's live save directory into a portable ZIP archive
    /// suitable for exporting to Apple Files / iCloud Drive / AirDrop.
    func exportSaveArchiveData(for item: GameItem, snapshot: SaveSnapshotInfo? = nil) -> (filename: String, data: Data)? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = snapshot?.name ?? formatter.string(from: Date())
        let safeTitle = item.title
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let filename = "\(safeTitle.isEmpty ? "AriaS" : safeTitle)-save-\(stamp).zip"

        let tempZip = fm.temporaryDirectory.appendingPathComponent("arias-save-export-\(UUID().uuidString).zip")
        defer { try? fm.removeItem(at: tempZip) }

        if let snapshot {
            guard fm.fileExists(atPath: snapshot.url.path) else {
                showToast("快照目录不存在，无法导出。")
                return nil
            }
            do {
                let count = try ZipExtractor.createArchive(fromDirectory: snapshot.url, to: tempZip)
                guard count > 0 else {
                    showToast("该快照中没有可导出的存档文件。")
                    return nil
                }
                let data = try Data(contentsOf: tempZip)
                return (filename, data)
            } catch {
                showToast("打包存档失败：\(error.localizedDescription)")
                return nil
            }
        }

        guard let resolved = resolveSaveDirectory(for: item) else {
            showToast("无法访问存档目录，请检查授权。")
            return nil
        }
        defer { resolved.stopScope() }
        guard fm.fileExists(atPath: resolved.url.path) else {
            showToast("当前游戏尚无存档可导出。")
            return nil
        }
        do {
            let count = try ZipExtractor.createArchive(fromDirectory: resolved.url, to: tempZip)
            guard count > 0 else {
                showToast("存档目录为空，暂无可导出文件。")
                return nil
            }
            let data = try Data(contentsOf: tempZip)
            return (filename, data)
        } catch {
            showToast("打包存档失败：\(error.localizedDescription)")
            return nil
        }
    }

    /// Imports a `.zip` save archive from Apple Files / iCloud Drive into the game's save directory.
    /// Automatically creates a local safety snapshot before overwriting so progress is never lost.
    func importSaveArchive(from zipURL: URL, for item: GameItem) {
        let accessed = zipURL.startAccessingSecurityScopedResource()
        defer { if accessed { zipURL.stopAccessingSecurityScopedResource() } }

        guard let resolved = resolveSaveDirectory(for: item) else {
            showToast("无法访问目标存档目录，请检查授权。")
            return
        }
        defer { resolved.stopScope() }

        let saveDir = resolved.url
        if fm.fileExists(atPath: saveDir.path) {
            let stamp = "pre-import-\(Int(Date().timeIntervalSince1970))"
            let safetyDst = saveBackupsRootDir
                .appendingPathComponent(item.id.uuidString, isDirectory: true)
                .appendingPathComponent(stamp, isDirectory: true)
            _ = LilaSCoreBridge.backupSaveDir(from: saveDir, to: safetyDst)
        }

        let stageDir = fm.temporaryDirectory.appendingPathComponent("arias-save-import-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: stageDir) }

        do {
            let count = try ZipExtractor.extract(zipURL: zipURL, to: stageDir)
            guard count > 0 else {
                showToast("所选压缩包里没有存档文件。")
                return
            }
            let effectiveSource = resolveEffectiveGameRoot(in: stageDir)
            try fm.createDirectory(at: saveDir, withIntermediateDirectories: true)
            let rc = LilaSCoreBridge.backupSaveDir(from: effectiveSource, to: saveDir)
            showToast(rc == 0 ? "已从文件导入 \(count) 个存档文件（原存档已自动备份）" : "写入存档失败（错误码 \(rc)）")
        } catch {
            showToast("导入存档失败：\(error.localizedDescription)")
        }
    }

    private func applyDetectionReport(_ report: EngineDetectionResult, toIndex idx: Int) {
        games[idx].engineId = report.engineId
        games[idx].engineName = report.engineName
        games[idx].renderMode = report.parsedRenderMode
        games[idx].engineStage = report.stage
        games[idx].confidence = report.confidence
        games[idx].entryFile = report.entryFile
        if !report.coverRelPath.isEmpty {
            games[idx].coverRelPath = report.coverRelPath
        }
        games[idx].needsStartupTjs = report.needsStartupTjs
        games[idx].signals = report.signals
    }

    /// Detects the engine at `rootURL`; if `rootURL` is a wrapper folder (Unknown Engine),
    /// drills up to `maxDepth` subdirectories to find the real game root (e.g. `天使纷扰/天使纷扰全CG版`).
    private func detectGameWithNestedSearch(at rootURL: URL, maxDepth: Int = 3) -> (effectiveURL: URL, report: EngineDetectionResult) {
        let direct = LilaSCoreBridge.detectGame(at: rootURL)
        if direct.engineId != "unknown" && direct.confidence > 0 {
            return (rootURL, direct)
        }

        let skipNames: Set<String> = [
            "__macosx", "savedata", "save", "saves", "logs", "log",
            "cg", "bgm", "voice", "movie", "movies", "sound", "se", "system", "data"
        ]
        var queue: [(url: URL, depth: Int)] = [(rootURL, 0)]
        var best: (url: URL, report: EngineDetectionResult, depth: Int)? = nil
        var inspected = 0

        while !queue.isEmpty && inspected < 40 {
            let current = queue.removeFirst()
            guard current.depth < maxDepth else { continue }
            guard let children = try? fm.contentsOfDirectory(
                at: current.url,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            let subdirs = children
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }

            for sub in subdirs {
                let lower = sub.lastPathComponent.lowercased()
                if skipNames.contains(lower) { continue }
                inspected += 1
                let subReport = LilaSCoreBridge.detectGame(at: sub)
                if subReport.engineId != "unknown" && subReport.confidence > 0 {
                    if let existing = best {
                        if subReport.confidence > existing.report.confidence {
                            best = (sub, subReport, current.depth + 1)
                        }
                    } else {
                        best = (sub, subReport, current.depth + 1)
                    }
                    // High-confidence match found cleanly inside wrapper folder
                    if subReport.confidence >= 85 {
                        return (sub, subReport)
                    }
                } else if current.depth + 1 < maxDepth {
                    queue.append((sub, current.depth + 1))
                }
            }
        }

        if let best {
            return (best.url, best.report)
        }
        return (rootURL, direct)
    }

    private func makeGameItem(
        from report: EngineDetectionResult,
        mode: ImportMode,
        storedPath: String,
        relativeSubpath: String?,
        bookmark: Data?
    ) -> GameItem {
        // [Muse 2026-12-11] 编码统一规则（M4 / QK-REVIEW 服务层“编码规则三处冲突”）：
        // Rust 识别结果优先 → 用户设置（设置页“默认编码”）兜底 → 最后默认 sjis（日文游戏占多数）。
        // 原文：let enc: TextEncodingOption = (report.parsedEncoding == .sjis && defaultEncoding == .gbk)
        //     ? defaultEncoding
        //     : report.parsedEncoding
        // 原文把 detector 建议的 sjis 在用户默认 gbk 时强改成 gbk，与 Rust 侧“tyrano/renpy/krkr→utf8、
        // 繁体→big5、日文→sjis、简体→gbk、否则→sjis”（detector.rs）直接冲突；且 defaultEncoding
        // 目前是未持久化的会话内设置（每次启动回落 .gbk，见 GameLibraryStore init 与 SettingsView），
        // 等于几乎所有日文游戏都被静默改成 gbk。改后：只有识别完全失败（unknown 且 confidence==0）
        // 才用用户设置；用户设置是 .auto（无偏好）时再落到 .sjis。单游戏仍可在详情页改编码
        // （GameDetailSheet 的“文本编码”Picker），不受本规则影响。
        let enc: TextEncodingOption = {
            if report.engineId != "unknown" || report.confidence > 0 {
                return report.parsedEncoding
            }
            return defaultEncoding == .auto ? .sjis : defaultEncoding
        }()

        return GameItem(
            id: UUID(),
            title: report.title,
            engineId: report.engineId,
            engineName: report.engineName,
            renderMode: report.parsedRenderMode,
            engineStage: report.stage,
            confidence: report.confidence,
            entryFile: report.entryFile,
            coverRelPath: report.coverRelPath,
            customCoverFileName: nil,
            importMode: mode,
            storedPath: storedPath,
            relativeSubpath: relativeSubpath,
            bookmarkData: bookmark,
            encoding: enc,
            customFontFileName: nil,
            patchSubdir: nil,
            needsStartupTjs: report.needsStartupTjs,
            signals: report.signals,
            addedAt: Date(),
            lastPlayedAt: nil,
            playSeconds: 0
        )
    }

    private func uniqueGameDirectory(named rawName: String) -> URL {
        let sanitized = rawName.isEmpty ? "ImportedGame" : rawName
        var candidate = documentsGamesDir.appendingPathComponent(sanitized, isDirectory: true)
        var suffix = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = documentsGamesDir.appendingPathComponent("\(sanitized)-\(suffix)", isDirectory: true)
            suffix += 1
        }
        return candidate
    }

    private func resolveEffectiveGameRoot(in extractedDir: URL) -> URL {
        guard let entries = try? fm.contentsOfDirectory(
            at: extractedDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ), entries.count == 1,
        let only = entries.first,
        (try? only.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            return extractedDir
        }
        return only
    }
}
