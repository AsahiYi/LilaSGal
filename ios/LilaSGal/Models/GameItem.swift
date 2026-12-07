import Foundation

enum RenderModeKind: String, Codable, Sendable {
    case nativeView = "native_view"
    case cpuRgba8 = "cpu_rgba8"
    case webview = "webview"
    case unknown = "unknown"

    var label: String {
        switch self {
        case .nativeView: return "Metal 直绘 (Mode A)"
        case .cpuRgba8: return "Metal 帧画布 (Mode B)"
        case .webview: return "WebKit 容器 (Mode C)"
        case .unknown: return "待识别"
        }
    }
}

enum TextEncodingOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto = "auto"
    case gbk = "gbk"
    case sjis = "sjis"
    case big5 = "big5"
    case utf8 = "utf8"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "自动识别"
        case .gbk: return "简体中文 (GBK / CP936)"
        case .sjis: return "日文原版 (Shift-JIS / CP932)"
        case .big5: return "繁体中文 (Big5 / CP950)"
        case .utf8: return "Unicode (UTF-8)"
        }
    }
}

enum ImportMode: String, Codable, Sendable {
    case inPlaceBookmark = "in_place_bookmark"
    case managedDocuments = "managed_documents"

    var badgeText: String {
        switch self {
        case .inPlaceBookmark: return "原地直玩"
        case .managedDocuments: return "本地目录"
        }
    }
}

struct EngineCandidateDTO: Codable, Hashable, Sendable {
    let engineId: String
    let engineName: String
    let confidence: Int

    enum CodingKeys: String, CodingKey {
        case engineId = "engine_id"
        case engineName = "engine_name"
        case confidence
    }
}

struct EngineDetectionResult: Codable, Sendable {
    let engineId: String
    let engineName: String
    let renderMode: String
    let stage: Int
    let confidence: Int
    let title: String
    let entryFile: String
    let coverRelPath: String
    let recommendedEncoding: String
    let needsStartupTjs: Bool
    let signals: [String]
    let candidates: [EngineCandidateDTO]

    enum CodingKeys: String, CodingKey {
        case engineId = "engine_id"
        case engineName = "engine_name"
        case renderMode = "render_mode"
        case stage
        case confidence
        case title
        case entryFile = "entry_file"
        case coverRelPath = "cover_rel_path"
        case recommendedEncoding = "recommended_encoding"
        case needsStartupTjs = "needs_startup_tjs"
        case signals
        case candidates
    }

    var parsedRenderMode: RenderModeKind {
        RenderModeKind(rawValue: renderMode) ?? .unknown
    }

    var parsedEncoding: TextEncodingOption {
        TextEncodingOption(rawValue: recommendedEncoding) ?? .gbk
    }
}

struct GameItem: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var title: String
    var engineId: String
    var engineName: String
    var renderMode: RenderModeKind
    var engineStage: Int
    var confidence: Int
    var entryFile: String
    var coverRelPath: String
    var customCoverFileName: String? = nil
    var importMode: ImportMode
    /// Relative path under Documents/Games when managed, or display path when bookmarked.
    var storedPath: String
    /// Optional nested game root subdirectory inside an in-place bookmarked folder.
    var relativeSubpath: String? = nil
    /// Security-scoped bookmark data when imported in-place from Files app.
    var bookmarkData: Data?
    var encoding: TextEncodingOption
    var customFontFileName: String?
    var patchSubdir: String?
    var needsStartupTjs: Bool
    var signals: [String]
    var addedAt: Date
    var lastPlayedAt: Date?
    var playSeconds: Int
}
