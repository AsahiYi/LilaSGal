import Foundation

#if canImport(LilaSCore)
import LilaSCore
#endif

/// Safe Swift bridge over `rust/lilas-core` (`LilaSCore.xcframework`).
enum LilaSCoreBridge {
    static var abiVersion: UInt32 {
        #if canImport(LilaSCore)
        return lilas_core_abi_version()
        #else
        return 0
        #endif
    }

    static var versionString: String {
        #if canImport(LilaSCore)
        guard let ptr = lilas_core_version_string() else {
            return "0.1.0 (unknown)"
        }
        defer { lilas_string_free(ptr) }
        return String(cString: ptr)
        #else
        return "0.1.0 (Swift Preview Stub)"
        #endif
    }

    static func detectGame(at directoryURL: URL) -> EngineDetectionResult {
        #if canImport(LilaSCore)
        let rawJSON: String = directoryURL.path.withCString { cPath in
            guard let ptr = lilas_detect_game_json(cPath) else {
                return "{}"
            }
            defer { lilas_string_free(ptr) }
            return String(cString: ptr)
        }
        if let data = rawJSON.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(EngineDetectionResult.self, from: data) {
            return decoded
        }
        #endif

        return EngineDetectionResult(
            engineId: "unknown",
            engineName: "未识别引擎",
            renderMode: RenderModeKind.unknown.rawValue,
            stage: 0,
            confidence: 0,
            title: directoryURL.lastPathComponent,
            entryFile: "",
            coverRelPath: "",
            recommendedEncoding: TextEncodingOption.gbk.rawValue,
            needsStartupTjs: false,
            signals: [],
            candidates: []
        )
    }

    /// Returns 0 on success, -6 if `startup.tjs` already exists, negative on I/O error.
    @discardableResult
    static func ensureStartupTjs(at directoryURL: URL) -> Int32 {
        #if canImport(LilaSCore)
        return directoryURL.path.withCString { lilas_ensure_krkr_startup_tjs($0) }
        #else
        return -4
        #endif
    }

    @discardableResult
    static func backupSaveDir(from saveDir: URL, to backupDir: URL) -> Int32 {
        #if canImport(LilaSCore)
        return saveDir.path.withCString { src in
            backupDir.path.withCString { dst in
                lilas_backup_save_dir(src, dst)
            }
        }
        #else
        return -4
        #endif
    }

    @discardableResult
    static func restoreSaveDir(from backupDir: URL, to saveDir: URL) -> Int32 {
        #if canImport(LilaSCore)
        return backupDir.path.withCString { src in
            saveDir.path.withCString { dst in
                lilas_restore_save_dir(src, dst)
            }
        }
        #else
        return -4
        #endif
    }
}
