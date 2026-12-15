import Foundation

struct BundledEngineDescriptor: Identifiable, Hashable {
    let engineId: String
    let frameworkName: String
    let displayName: String
    let licenseSummary: String
    let isInstalled: Bool
    let binaryURL: URL?

    var id: String { engineId }
}

/// Discovers compliant embedded dynamic engine frameworks inside `LilaSGal.app/Frameworks/`.
enum EngineRegistry {
    private struct KnownEngine {
        let engineId: String
        let frameworkName: String
        let displayName: String
        let licenseSummary: String
    }

    private static let knownEngines: [KnownEngine] = [
        KnownEngine(
            engineId: "krkr",
            frameworkName: "krkr2",
            displayName: "KiriKiri2 (吉里吉里)",
            licenseSummary: "BSD / MIT / Apache-2.0"
        ),
        KnownEngine(
            engineId: "artemis",
            frameworkName: "artemis",
            displayName: "Artemis Engine",
            licenseSummary: "MPL-2.0"
        ),
        KnownEngine(
            engineId: "siglus",
            frameworkName: "siglus_rs",
            displayName: "Siglus / RealLive / AVG32",
            licenseSummary: "MPL-2.0"
        ),
        KnownEngine(
            engineId: "ethornell",
            frameworkName: "ethornell_rs",
            displayName: "BGI / Ethornell",
            licenseSummary: "MPL-2.0"
        ),
        KnownEngine(
            engineId: "fvp",
            frameworkName: "rfvp",
            displayName: "FVP / Favorite",
            licenseSummary: "MPL-2.0"
        ),
        KnownEngine(
            engineId: "softpal",
            frameworkName: "sena_rs",
            displayName: "SoftPAL (Sena)",
            licenseSummary: "MPL-2.0"
        ),
        // [Codex 2026-12-14] 独立 CPU 框架，由加载器检查是否已内置。
        KnownEngine(
            engineId: "cmvs",
            frameworkName: "LilaCMVS",
            displayName: "CMVS / CVNS",
            licenseSummary: "MIT OR Apache-2.0"
        ),
        // [Muse 2026-12-11] ONS 进引擎列表（Yi 要求）：框架未编成/未内置前
        // isInstalled=false，设置页如实显示「开发中」，不假装就绪；
        // LilaONS.framework 一旦随包内置，状态自动变「已内置就绪」。
        // detector 的 engine_id 是 "onscripter"（rust detector.rs），
        // manifest 里 id 是 "ons"，两个都映射到 LilaONS。
        KnownEngine(
            engineId: "onscripter",
            frameworkName: "LilaONS",
            displayName: "NScripter / ONScripter",
            licenseSummary: "商业授权许可 (Author Granted)"
        ),
        KnownEngine(
            engineId: "crysirror",
            frameworkName: "crysirror",
            displayName: "CrySirror 2D 多引擎核心",
            licenseSummary: "商业授权许可 (Author Granted)"
        ),
    ]

    static func frameworkBinaryURL(named frameworkName: String) -> URL? {
        var searchRoots: [URL] = []
        if let fwRoot = Bundle.main.privateFrameworksURL {
            searchRoots.append(fwRoot)
        }
        let fallbackRoot = Bundle.main.bundleURL.appendingPathComponent("Frameworks", isDirectory: true)
        if !searchRoots.contains(fallbackRoot) {
            searchRoots.append(fallbackRoot)
        }

        for root in searchRoots {
            let candidate = root
                .appendingPathComponent("\(frameworkName).framework", isDirectory: true)
                .appendingPathComponent(frameworkName, isDirectory: false)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    static func frameworkName(for engineId: String) -> String? {
        switch engineId {
        case "krkr":
            return "krkr2"
        case "artemis":
            return "artemis"
        case "siglus", "reallive", "avg32", "uk2":
            return "siglus_rs"
        case "ethornell":
            return "ethornell_rs"
        case "fvp":
            return "rfvp"
        case "cmvs": return "LilaCMVS"
        case "softpal":
            return "sena_rs"
        // [Muse 2026-12-11] ONS：detector 给 "onscripter"，manifest 给 "ons"。
        case "onscripter", "ons":
            return "LilaONS"
        // [AGT-Neon 2026-12-15] CrySirror 2D unified core (18+ VN & RPG engines, author-granted)
        case "crysirror", "renpy", "catsystem2", "qlie", "advhd", "willplus",
             "system4", "system-nnn", "adv32", "circus", "livemaker", "majiro",
             "musica", "n2system", "malie", "exhibit", "rgss", "rpg2k", "wolf",
             "flash", "sugarpot", "rscript", "n-system":
            return "crysirror"
        default:
            return nil
        }
    }

    static func descriptor(for engineId: String) -> BundledEngineDescriptor? {
        guard let fwName = frameworkName(for: engineId),
              let entry = knownEngines.first(where: { $0.frameworkName == fwName }) else {
            return nil
        }
        let url = frameworkBinaryURL(named: entry.frameworkName)
        return BundledEngineDescriptor(
            engineId: entry.engineId,
            frameworkName: entry.frameworkName,
            displayName: entry.displayName,
            licenseSummary: entry.licenseSummary,
            isInstalled: url != nil,
            binaryURL: url
        )
    }

    static var allDescriptors: [BundledEngineDescriptor] {
        knownEngines.map { entry in
            let url = frameworkBinaryURL(named: entry.frameworkName)
            return BundledEngineDescriptor(
                engineId: entry.engineId,
                frameworkName: entry.frameworkName,
                displayName: entry.displayName,
                licenseSummary: entry.licenseSummary,
                isInstalled: url != nil,
                binaryURL: url
            )
        }
    }
}
