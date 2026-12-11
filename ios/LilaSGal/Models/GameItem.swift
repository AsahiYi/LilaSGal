import Foundation

/// [Muse 2026-12-11] 注释：nativeView 目前无引擎声明——detector 已把 siglus / ethornell / fvp
/// 的 render_mode 从 native_view 同步为 cpu_rgba8（见 rust/lilas-core/src/detector.rs 的
/// engine_meta 注释），manifest.json 六引擎也全是 cpu_rgba8；宿主实测所有已安装引擎都走
/// cpu_rgba8 的 Metal 帧画布（PlayerContainerView.swift 的 [Muse 2026-12-11] 注释）。
/// 本 case 仅为 ABI 兼容保留（lilas_core.h 仍定义 LILAS_RENDER_NATIVE_VIEW），对应分支是
/// 未接线的占位，不代表任一已接入引擎的实际渲染路径。本次只加注释，不改行为。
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
        // [Muse 2026-12-11] 原文：TextEncodingOption(rawValue: recommendedEncoding) ?? .gbk
        // 原因：编码统一（M4 / QK-REVIEW 服务层“编码规则三处冲突”）——Rust 识别结果优先、用户设置兜底、
        // 最后默认 sjis（日文游戏占多数）而不是 gbk；未知/非法值（detector 正常只返回 utf8/big5/sjis/gbk，
        // 见 rust/lilas-core/src/detector.rs）不再静默落到 gbk。detectGame 失败兜底与 makeGameItem
        // 的同款改动见 LilaSCoreBridge.swift 与 GameLibraryStore.swift 的 [Muse 2026-12-11] 注释。
        TextEncodingOption(rawValue: recommendedEncoding) ?? .sjis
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
