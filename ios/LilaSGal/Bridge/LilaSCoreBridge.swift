import Foundation

/// Safe Swift bridge over `rust/lilas-core` (`LilaSCore.xcframework`),
/// imported directly through `LilaSGal-Bridging-Header.h`.
enum LilaSCoreBridge {
    private static let decoder = JSONDecoder()

    static var abiVersion: UInt32 {
        lilas_core_abi_version()
    }

    static var versionString: String {
        guard let ptr = lilas_core_version_string() else {
            return "0.2.2 (unknown)"
        }
        defer { lilas_string_free(ptr) }
        return String(cString: ptr)
    }

    static func detectGame(at directoryURL: URL) -> EngineDetectionResult {
        let rawJSON: String = directoryURL.path.withCString { cPath in
            guard let ptr = lilas_detect_game_json(cPath) else {
                return "{}"
            }
            defer { lilas_string_free(ptr) }
            return String(cString: ptr)
        }
        if let data = rawJSON.data(using: .utf8),
           let decoded = try? decoder.decode(EngineDetectionResult.self, from: data) {
            return decoded
        }

        return EngineDetectionResult(
            engineId: "unknown",
            engineName: "未识别引擎",
            renderMode: RenderModeKind.unknown.rawValue,
            stage: 0,
            confidence: 0,
            title: directoryURL.lastPathComponent,
            entryFile: "",
            coverRelPath: "",
            // [Muse 2026-12-11] 原文：recommendedEncoding: TextEncodingOption.gbk.rawValue
            // 原因：编码统一（M4 / QK-REVIEW 服务层“编码规则三处冲突”）——这是 Rust 检测完全失败
            // （JSON 为空/解码失败）时的兜底，没有任何 Rust 识别结果，不应冒充一次“gbk 推荐”；
            // 按统一规则“Rust 结果优先、用户设置兜底、最后默认 sjis（日文游戏占多数）”落到 sjis。
            // GameLibraryStore.makeGameItem 遇到 unknown + confidence==0 时还会再用用户设置兜底。
            recommendedEncoding: TextEncodingOption.sjis.rawValue,
            needsStartupTjs: false,
            signals: [],
            candidates: []
        )
    }

    /// Returns 0 on success, -6 if `startup.tjs` already exists, negative on I/O error.
    @discardableResult
    static func ensureStartupTjs(at directoryURL: URL) -> Int32 {
        directoryURL.path.withCString { lilas_ensure_krkr_startup_tjs($0) }
    }

    @discardableResult
    static func backupSaveDir(from saveDir: URL, to backupDir: URL) -> Int32 {
        saveDir.path.withCString { src in
            backupDir.path.withCString { dst in
                lilas_backup_save_dir(src, dst)
            }
        }
    }

    @discardableResult
    static func restoreSaveDir(from backupDir: URL, to saveDir: URL) -> Int32 {
        backupDir.path.withCString { src in
            saveDir.path.withCString { dst in
                lilas_restore_save_dir(src, dst)
            }
        }
    }
}
