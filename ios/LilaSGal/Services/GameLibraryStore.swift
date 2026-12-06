import Foundation
import SwiftUI

@MainActor
final class GameLibraryStore: ObservableObject {
    @Published var games: [GameItem] = []
    @Published var defaultEncoding: TextEncodingOption = .gbk
    @Published var statusBanner: String?
    @Published var isBusy: Bool = false

    private let fm = FileManager.default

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
        loadCatalog()
        refreshManagedDocumentsGames()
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
    func refreshManagedDocumentsGames() {
        guard let children = try? fm.contentsOfDirectory(
            at: documentsGamesDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        var changed = false
        for url in children {
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            let rel = url.lastPathComponent
            if games.contains(where: { $0.importMode == .managedDocuments && $0.storedPath == rel }) {
                continue
            }
            let report = LilaSCoreBridge.detectGame(at: url)
            let item = makeGameItem(from: report, mode: .managedDocuments, storedPath: rel, bookmark: nil)
            games.insert(item, at: 0)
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
        let report = LilaSCoreBridge.detectGame(at: folderURL)
        let pathDisplay = folderURL.lastPathComponent

        if let idx = games.firstIndex(where: { $0.importMode == .inPlaceBookmark && $0.storedPath == pathDisplay }) {
            games[idx].bookmarkData = bookmark
            games[idx].engineId = report.engineId
            games[idx].engineName = report.engineName
            games[idx].renderMode = report.parsedRenderMode
            games[idx].confidence = report.confidence
            games[idx].entryFile = report.entryFile
            games[idx].coverRelPath = report.coverRelPath
            games[idx].needsStartupTjs = report.needsStartupTjs
            games[idx].signals = report.signals
            statusBanner = "已刷新原地目录：\(games[idx].title)（\(report.engineName)）"
        } else {
            let item = makeGameItem(from: report, mode: .inPlaceBookmark, storedPath: pathDisplay, bookmark: bookmark)
            games.insert(item, at: 0)
            statusBanner = "已原地导入：\(item.title)（\(report.engineName)）"
        }
        saveCatalog()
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

                // Flatten single nested root directory if the archive wrapped all files inside one folder.
                let effectiveDir = resolveEffectiveGameRoot(in: targetDir)
                let report = LilaSCoreBridge.detectGame(at: effectiveDir)
                let relPath = effectiveDir.path.replacingOccurrences(of: documentsGamesDir.path + "/", with: "")
                let item = makeGameItem(from: report, mode: .managedDocuments, storedPath: relPath, bookmark: nil)
                games.insert(item, at: 0)
                saveCatalog()
                statusBanner = "解压完成（\(count) 个文件）：\(item.title) → \(report.engineName)"
            } catch {
                try? fm.removeItem(at: targetDir)
                statusBanner = "解压失败：\(error.localizedDescription)"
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
            guard let url = try? URL(
                resolvingBookmarkData: data,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) else {
                return nil
            }
            let accessed = url.startAccessingSecurityScopedResource()
            return (url, {
                if accessed { url.stopAccessingSecurityScopedResource() }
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
        games.removeAll { $0.id == item.id }
        saveCatalog()
        statusBanner = deleteManagedFiles ? "已删除游戏与本地文件：\(item.title)" : "已从游戏库移除：\(item.title)"
    }

    func fixStartupTjs(for item: GameItem) {
        guard let resolved = resolveGameURL(for: item) else {
            statusBanner = "无法访问游戏目录，请重新授权。"
            return
        }
        defer { resolved.stopScope() }
        let rc = LilaSCoreBridge.ensureStartupTjs(at: resolved.url)
        switch rc {
        case 0:
            var copy = item
            copy.needsStartupTjs = false
            updateGame(copy)
            statusBanner = "已自动补全 startup.tjs：\(item.title)"
        case -6:
            statusBanner = "目录中已存在 startup.tjs，未覆盖原文件。"
        default:
            statusBanner = "写入 startup.tjs 失败（错误码 \(rc)），请确认目录可写。"
        }
    }

    func backupSaves(for item: GameItem) {
        guard let resolved = resolveGameURL(for: item) else {
            statusBanner = "无法访问游戏目录，请重新授权。"
            return
        }
        defer { resolved.stopScope() }

        let saveDir = resolved.url.appendingPathComponent("savedata", isDirectory: true)
        guard fm.fileExists(atPath: saveDir.path) else {
            statusBanner = "当前游戏目录下暂无 savedata 存档目录。"
            return
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let dst = saveBackupsRootDir
            .appendingPathComponent(item.id.uuidString, isDirectory: true)
            .appendingPathComponent(stamp, isDirectory: true)

        let rc = LilaSCoreBridge.backupSaveDir(from: saveDir, to: dst)
        statusBanner = rc == 0 ? "存档快照已备份（\(stamp)）" : "存档备份失败（错误码 \(rc)）"
    }

    private func makeGameItem(
        from report: EngineDetectionResult,
        mode: ImportMode,
        storedPath: String,
        bookmark: Data?
    ) -> GameItem {
        let enc: TextEncodingOption = (report.parsedEncoding == .sjis && defaultEncoding == .gbk)
            ? defaultEncoding
            : report.parsedEncoding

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
            importMode: mode,
            storedPath: storedPath,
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
