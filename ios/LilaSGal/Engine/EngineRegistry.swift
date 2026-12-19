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
/// Prefers repackaged `AriaS*.framework` names while seamlessly falling back to legacy
/// framework names so local simulator builds stay compatible without forced rebuilds.
enum EngineRegistry {
    private struct KnownEngine {
        let engineId: String
        let frameworkName: String
        let legacyFrameworkName: String
        let displayName: String
        let licenseSummary: String
    }

    private static let knownEngines: [KnownEngine] = [
        KnownEngine(
            engineId: "krkr",
            frameworkName: "AriaSKrKr",
            legacyFrameworkName: "krkr2",
            displayName: "KiriKiri2 (吉里吉里)",
            licenseSummary: "BSD / MIT / Apache-2.0"
        ),
        KnownEngine(
            engineId: "artemis",
            frameworkName: "AriaSArtemis",
            legacyFrameworkName: "artemis",
            displayName: "Artemis Engine",
            licenseSummary: "MPL-2.0"
        ),
        KnownEngine(
            engineId: "siglus",
            frameworkName: "AriaSSiglus",
            legacyFrameworkName: "siglus_rs",
            displayName: "Siglus / RealLive / AVG32",
            licenseSummary: "MPL-2.0"
        ),
        KnownEngine(
            engineId: "ethornell",
            frameworkName: "AriaSEthornell",
            legacyFrameworkName: "ethornell_rs",
            displayName: "BGI / Ethornell",
            licenseSummary: "MPL-2.0"
        ),
        KnownEngine(
            engineId: "fvp",
            frameworkName: "AriaSFVP",
            legacyFrameworkName: "rfvp",
            displayName: "FVP / Favorite",
            licenseSummary: "MPL-2.0"
        ),
        KnownEngine(
            engineId: "softpal",
            frameworkName: "AriaSSoftPAL",
            legacyFrameworkName: "sena_rs",
            displayName: "SoftPAL (Sena)",
            licenseSummary: "MPL-2.0"
        ),
        KnownEngine(
            engineId: "cmvs",
            frameworkName: "AriaSCMVS",
            legacyFrameworkName: "LilaCMVS",
            displayName: "CMVS / CVNS",
            licenseSummary: "MIT OR Apache-2.0"
        ),
        KnownEngine(
            engineId: "onscripter",
            frameworkName: "AriaSONS",
            legacyFrameworkName: "LilaONS",
            displayName: "NScripter / ONScripter",
            licenseSummary: "商业授权许可 (Author Granted)"
        ),
        KnownEngine(
            engineId: "crysirror",
            frameworkName: "AriaSUnified",
            legacyFrameworkName: "crysirror",
            displayName: "AriaS 2D 多引擎核心",
            licenseSummary: "商业授权许可 (Author Granted)"
        ),
        KnownEngine(
            engineId: "leaf",
            frameworkName: "AriaSLeaf",
            legacyFrameworkName: "leaf",
            displayName: "Leaf / Aquaplus (WA2)",
            licenseSummary: "MIT"
        ),
    ]

    static func frameworkBinaryURL(named frameworkName: String, fallback legacyName: String? = nil) -> URL? {
        var searchRoots: [URL] = []
        if let fwRoot = Bundle.main.privateFrameworksURL {
            searchRoots.append(fwRoot)
        }
        let fallbackRoot = Bundle.main.bundleURL.appendingPathComponent("Frameworks", isDirectory: true)
        if !searchRoots.contains(fallbackRoot) {
            searchRoots.append(fallbackRoot)
        }

        let candidates: [String] = {
            if let legacyName, !legacyName.isEmpty, legacyName != frameworkName {
                return [frameworkName, legacyName]
            }
            return [frameworkName]
        }()

        for name in candidates {
            for root in searchRoots {
                let candidate = root
                    .appendingPathComponent("\(name).framework", isDirectory: true)
                    .appendingPathComponent(name, isDirectory: false)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
        }
        return nil
    }

    static func frameworkName(for engineId: String) -> String? {
        switch engineId {
        case "krkr":
            return "AriaSKrKr"
        case "artemis":
            return "AriaSArtemis"
        case "siglus", "reallive", "avg32", "uk2":
            return "AriaSSiglus"
        case "ethornell":
            return "AriaSEthornell"
        case "fvp":
            return "AriaSFVP"
        case "cmvs":
            return "AriaSCMVS"
        case "softpal":
            return "AriaSSoftPAL"
        case "onscripter", "ons":
            return "AriaSONS"
        case "leaf":
            return "AriaSLeaf"
        case "crysirror", "renpy", "catsystem2", "qlie", "advhd", "willplus",
             "system4", "system-nnn", "adv32", "circus", "livemaker", "majiro",
             "musica", "n2system", "malie", "exhibit", "rgss", "rpg2k", "wolf",
             "flash", "sugarpot", "rscript", "n-system":
            return "AriaSUnified"
        default:
            return nil
        }
    }

    static func descriptor(for engineId: String) -> BundledEngineDescriptor? {
        guard let fwName = frameworkName(for: engineId),
              let entry = knownEngines.first(where: { $0.frameworkName == fwName }) else {
            return nil
        }
        let url = frameworkBinaryURL(named: entry.frameworkName, fallback: entry.legacyFrameworkName)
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
            let url = frameworkBinaryURL(named: entry.frameworkName, fallback: entry.legacyFrameworkName)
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
