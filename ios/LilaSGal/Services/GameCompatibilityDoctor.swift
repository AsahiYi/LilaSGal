import Foundation
import SwiftUI
import UIKit

/// Severity level for an on-device compatibility check finding.
enum CompatibilitySeverity: String, Sendable {
    case ok
    case info
    case warning
    case blocker

    var iconName: String {
        switch self {
        case .ok: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .blocker: return "xmark.octagon.fill"
        }
    }

    var tintColor: Color {
        switch self {
        case .ok: return .green
        case .info: return LilaSTheme.lilac
        case .warning: return .orange
        case .blocker: return Color(red: 0.96, green: 0.36, blue: 0.36)
        }
    }
}

/// Optional safe one-tap fix that AriaS can perform directly without external AI or modifying user originals destructively.
enum CompatibilityQuickFix: Hashable, Sendable {
    case fixStartupTjs
    case switchEncoding(TextEncodingOption)
    case renameDuplicateFwp(relativePath: String)

    var buttonTitle: String {
        switch self {
        case .fixStartupTjs: return "一键补全 startup.tjs"
        case .switchEncoding(let enc): return "切换编码为 \(enc.displayName)"
        case .renameDuplicateFwp: return "屏蔽重复备份 .FWP"
        }
    }
}

struct CompatibilityFinding: Identifiable, Hashable, Sendable {
    let id: String
    let severity: CompatibilitySeverity
    let title: String
    let detail: String
    var quickFix: CompatibilityQuickFix? = nil
}

struct CompatibilityCheckReport: Sendable {
    let gameTitle: String
    let engineId: String
    let engineName: String
    let frameworkName: String
    let renderModeLabel: String
    let currentEncoding: TextEncodingOption
    let runtimeError: String?
    let totalEntriesScanned: Int
    let topLevelSnapshot: [String]
    let findings: [CompatibilityFinding]
    let aiRepairPrompt: String
    let isLikelyFixableByAI: Bool
}

/// Performs safe bounded read-only directory inspection for a cataloged PC visual novel folder,
/// flags known PC-to-iOS blockers honestly (distinguishing fixable layout/encoding/patch issues
/// from Windows-only encrypted wrapper executables), and generates a structured, privacy-sanitized
/// AI adaptation prompt so players can hand it directly to any AI assistant.
enum GameCompatibilityDoctor {
    private static let maxScanEntries = 240
    private static let windowsHookDlls: Set<String> = [
        "version.dll", "d3d9.dll", "dinput8.dll", "winmm.dll", "dsound.dll",
        "universalpatch.dll", "localeemulator.dll", "loader.dll", "krkr_hook.dll",
        "hook.dll", "patch.dll", "chs.dll", "cn.dll", "translate.dll",
    ]

    static func inspect(
        game: GameItem,
        rootURL: URL,
        runtimeError: String? = nil,
        recentLogTail: String? = nil
    ) -> CompatibilityCheckReport {
        let fm = FileManager.default
        let fwName = EngineRegistry.frameworkName(for: game.engineId) ?? (game.renderMode == .webview ? "WKWebView" : "none")
        let desc = EngineRegistry.descriptor(for: game.engineId)
        var findings: [CompatibilityFinding] = []
        var topLevelNames: [String] = []
        var topLevelDetails: [String] = []
        var nestedDirOnlyCandidate: String? = nil
        var chsWrapperExes: [String] = []
        var hookDlls: [String] = []
        var unextractedArchives: [String] = []
        var duplicateFwpRelPath: String? = nil
        var hasDataXp3 = false
        var hasStartupTjs = false
        var hasSceneInt = false
        var hasSiglusChsPack = false
        var hasCmvsScriptsPk = false
        var hasCmvsMosaicPk = false
        var hasCmvsUpdateCpz = false
        var hasBgiChsDataArc = false
        var totalScanned = 0

        let rawTop = (try? fm.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let sortedTop = rawTop.sorted {
            $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending
        }

        var topDirs: [URL] = []
        var topFiles: [URL] = []
        for url in sortedTop {
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            let isDir = vals?.isDirectory ?? false
            let sz = Int64(vals?.fileSize ?? 0)
            let name = url.lastPathComponent
            if isDir {
                topDirs.append(url)
                topLevelNames.append("\(name)/")
                if topLevelDetails.count < 48 {
                    topLevelDetails.append("\(name)/")
                }
            } else {
                topFiles.append(url)
                topLevelNames.append(name)
                if topLevelDetails.count < 48 {
                    topLevelDetails.append("\(name) (\(formatBytes(sz)))")
                }
            }
            totalScanned += 1

            let lower = name.lowercased()
            if !isDir {
                if lower == "data.xp3" { hasDataXp3 = true }
                if lower == "startup.tjs" { hasStartupTjs = true }
                if lower == "scene.int" { hasSceneInt = true }
                if lower.hasSuffix(".int.fwp") { duplicateFwpRelPath = name }
                if lower == "scene.chs" || lower == "scene.gbk" || lower == "scenezh.pck" || lower == "scene_chs.pck" || lower == "gameexe.chs" || lower == "gameexezh.dat" {
                    hasSiglusChsPack = true
                }
                if lower == "data01098.arc" { hasBgiChsDataArc = true }
                if lower.hasSuffix(".zip") || lower.hasSuffix(".rar") || lower.hasSuffix(".7z") {
                    unextractedArchives.append(name)
                }
                if lower.hasSuffix(".exe") && (lower.contains(".chs") || lower.contains("_chs") || lower.contains("_cn") || lower.contains("汉化") || lower.contains("patch") || lower.contains("loader")) {
                    chsWrapperExes.append(name)
                }
                if windowsHookDlls.contains(lower) {
                    hookDlls.append(name)
                }
            }
        }

        // Shallow 1-level child scan for Pk/, data/pack/, game/, etc.
        for subDir in topDirs.prefix(12) {
            guard totalScanned < maxScanEntries else { break }
            let subName = subDir.lastPathComponent
            let subLower = subName.lowercased()
            let children = (try? fm.contentsOfDirectory(
                at: subDir,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            for child in children.prefix(40) {
                totalScanned += 1
                let cName = child.lastPathComponent
                let cLower = cName.lowercased()
                let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if subLower == "pk" {
                    if cLower == "scripts.pk" { hasCmvsScriptsPk = true }
                    if cLower == "mosic.pk" { hasCmvsMosaicPk = true }
                }
                if subLower == "data" && isDir && cLower == "pack" {
                    let packItems = (try? fm.contentsOfDirectory(atPath: child.path)) ?? []
                    if packItems.contains(where: { $0.caseInsensitiveCompare("update.cpz") == .orderedSame }) {
                        hasCmvsUpdateCpz = true
                    }
                }
                if !isDir && cLower.hasSuffix(".int.fwp") && duplicateFwpRelPath == nil {
                    duplicateFwpRelPath = "\(subName)/\(cName)"
                }
                if topLevelDetails.count < 64 && (subLower == "pk" || subLower == "game" || subLower == "data") {
                    let csz = Int64((try? child.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                    topLevelDetails.append("  \(subName)/\(cName)\(isDir ? "/" : " (\(formatBytes(csz)))")")
                }
            }
        }

        if topFiles.isEmpty && topDirs.count == 1 {
            nestedDirOnlyCandidate = topDirs[0].lastPathComponent
        }

        // 1) Engine framework availability
        if game.engineId == "unknown" {
            findings.append(CompatibilityFinding(
                id: "unknown-engine",
                severity: .blocker,
                title: "未识别出受支持的视觉小说引擎",
                detail: "当前目录未匹配到 AriaS 内置引擎的关键封包特征；可能是目录套娃太深、未完整解压，或作品属于暂不支持的引擎（如 Unity / Unreal / 商业独立引擎）。"
            ))
        } else if game.renderMode != .webview && (desc?.isInstalled != true) {
            findings.append(CompatibilityFinding(
                id: "missing-framework",
                severity: .blocker,
                title: "当前安装包未内置 \(game.engineName) 运行框架",
                detail: "已识别为 \(game.engineName)，但本包未包含对应的动态引擎插件（\(fwName).framework）。"
            ))
        }

        // 2) Nested single folder or unextracted archives
        if let nested = nestedDirOnlyCandidate {
            findings.append(CompatibilityFinding(
                id: "nested-root",
                severity: .warning,
                title: "目录多套了一层子文件夹「\(nested)/」",
                detail: "根目录下只有 1 个子文件夹、没有任何游戏封包；建议在「文件」App 或电脑上把内层文件挪出，或重新直接导入「\(nested)」目录。"
            ))
        }
        if !unextractedArchives.isEmpty && topFiles.count <= unextractedArchives.count + 2 {
            findings.append(CompatibilityFinding(
                id: "unextracted-archive",
                severity: .warning,
                title: "检测到未解压的压缩包（\(unextractedArchives.prefix(2).joined(separator: ", "))）",
                detail: "请先完整解压压缩包（特别是 .rar / .7z），再导入解压后的游戏根目录。"
            ))
        }

        // 3) KiriKiri2 checks
        if game.engineId == "krkr" && !hasDataXp3 && !hasStartupTjs {
            findings.append(CompatibilityFinding(
                id: "krkr-startup-tjs",
                severity: .warning,
                title: "缺少启动入口 startup.tjs",
                detail: "当前目录未检测到 data.xp3 与 startup.tjs，部分精简版或民间补丁版可能无法直接引导启动。",
                quickFix: .fixStartupTjs
            ))
        }

        // 4) CatSystem2 duplicate .FWP backup check
        if let fwp = duplicateFwpRelPath, hasSceneInt || game.engineId == "catsystem2" {
            findings.append(CompatibilityFinding(
                id: "catsystem2-fwp",
                severity: .warning,
                title: "检测到冗余汉化备份文件（\(fwp)）",
                detail: "CatSystem2 引擎扫描所有 .int* 文件，汉化器遗留的重复备份「\(fwp)」容易导致场景头校验冲突启动失败。改名为 .bak 后即可解决。",
                quickFix: game.importMode == .managedDocuments ? .renameDuplicateFwp(relativePath: fwp) : nil
            ))
        }

        // 5) BGI / Ethornell Windows wrapper & encoding check
        if game.engineId == "ethornell" {
            if !chsWrapperExes.isEmpty || hasBgiChsDataArc {
                findings.append(CompatibilityFinding(
                    id: "bgi-chs-wrapper",
                    severity: .warning,
                    title: "检测到 Windows 外挂汉化壳（仅 PC 可解密）",
                    detail: "发现 \(chsWrapperExes.isEmpty ? "data01098.arc" : chsWrapperExes.joined(separator: ", "))。这类补丁把中文文本加密在 Windows .exe 壳里，iOS 无法执行 .exe（AI 改包也无法直接破解加密壳）。若正文乱码，请切换为「日文原版 (Shift-JIS)」游玩，或寻找已解包的直读版。",
                    quickFix: game.encoding == .gbk ? .switchEncoding(.sjis) : nil
                ))
            }
        }

        // 6) General Windows wrapper / hook DLL warning
        if (!chsWrapperExes.isEmpty || !hookDlls.isEmpty) && game.engineId != "ethornell" && game.engineId != "cmvs" {
            let names = (chsWrapperExes + hookDlls).prefix(4).joined(separator: ", ")
            findings.append(CompatibilityFinding(
                id: "win-hook-dll",
                severity: .info,
                title: "目录含 Windows 外挂程序/补丁库（\(names)）",
                detail: "iOS 无法运行 Windows .exe/.dll 外挂。如果汉化或补丁完全依赖这些 DLL 在内存打钩子，游戏可能会回退原版语言或报错，需整理为直读封包版。"
            ))
        }

        // 7) Siglus Chinese pack note
        if game.engineId == "siglus" && hasSiglusChsPack {
            findings.append(CompatibilityFinding(
                id: "siglus-chs",
                severity: .info,
                title: "已识别 Siglus 汉化/官中变体文件",
                detail: "AriaS 原生支持免改名优先读取 Gameexe.chs / SceneZH.pck 等中文文件；如出现编码异常，可在详情页切换文字编码。"
            ))
        }

        // 8) CMVS Amatsutsumi patch status
        if game.engineId == "cmvs" && hasCmvsScriptsPk {
            let modeDesc = hasCmvsMosaicPk
                ? "已检测到 Pk/Mosic.pk（步兵无码扩展），首次启动会自动解包 615 张图片至私有缓存。"
                : "已检测到标准汉化整合包（Pk/Scripts.pk + Graphic.pk）；若需步兵无码扩展，放入匹配版本的 Pk/Mosic.pk 即可自动生效。"
            findings.append(CompatibilityFinding(
                id: "cmvs-pack-status",
                severity: .ok,
                title: hasCmvsMosaicPk ? "CMVS 汉化 + 步兵扩展包完整" : "CMVS 汉化整合包结构正常",
                detail: modeDesc + (hasCmvsUpdateCpz ? "（已识别 v1.03 update.cpz）" : "")
            ))
        }

        // 9) Runtime error classification
        var likelyFixableByAI = true
        if let err = runtimeError, !err.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let lowerErr = err.lowercased()
            if lowerErr.contains("escapes capability root") || lowerErr.contains("symlink") {
                findings.insert(CompatibilityFinding(
                    id: "err-symlink",
                    severity: .warning,
                    title: "启动报错：目录含越界符号链接",
                    detail: "请把真实游戏文件完整拷贝到独立文件夹中再导入，不要使用指向外部目录的快捷方式或软链接。"
                ), at: 0)
            } else if lowerErr.contains("fwp") || lowerErr.contains("inconsistent scene-header") {
                findings.insert(CompatibilityFinding(
                    id: "err-fwp",
                    severity: .warning,
                    title: "启动报错：重复封包备份干扰",
                    detail: "请删除或重命名目录中多余的 .FWP / 备份归档文件（保留原始 .int）。"
                ), at: 0)
            } else if lowerErr.contains("not found") || lowerErr.contains("missing") || lowerErr.contains("缺少") || lowerErr.contains("decode") {
                findings.insert(CompatibilityFinding(
                    id: "err-missing-file",
                    severity: .warning,
                    title: "启动报错：缺少必需文件或补丁版本不匹配",
                    detail: err
                ), at: 0)
            } else {
                findings.insert(CompatibilityFinding(
                    id: "err-runtime",
                    severity: .blocker,
                    title: "最近一次启动报错",
                    detail: err
                ), at: 0)
                if lowerErr.contains("panic") || lowerErr.contains("shader") || lowerErr.contains("sigsegv") || lowerErr.contains("sigabrt") {
                    likelyFixableByAI = false
                }
            }
        }

        if game.engineId == "unknown" || (game.engineId == "ethornell" && (!chsWrapperExes.isEmpty || hasBgiChsDataArc)) {
            likelyFixableByAI = false
        }

        if findings.isEmpty {
            findings.append(CompatibilityFinding(
                id: "all-clear",
                severity: .ok,
                title: "基础目录结构与引擎特征正常",
                detail: "未发现明显的目录套娃、未解压压缩包或常见冲突文件。如仍遇到黑屏/乱码/报错，可复制下方「AI 适配诊断提示词」进一步分析。"
            ))
        }

        let prompt = buildAIRepairPrompt(
            game: game,
            frameworkName: fwName,
            topLevelDetails: topLevelDetails,
            findings: findings,
            runtimeError: runtimeError,
            recentLogTail: recentLogTail
        )

        return CompatibilityCheckReport(
            gameTitle: game.title,
            engineId: game.engineId,
            engineName: game.engineName,
            frameworkName: fwName,
            renderModeLabel: game.renderMode.label,
            currentEncoding: game.encoding,
            runtimeError: runtimeError,
            totalEntriesScanned: totalScanned,
            topLevelSnapshot: topLevelNames,
            findings: findings,
            aiRepairPrompt: prompt,
            isLikelyFixableByAI: likelyFixableByAI
        )
    }

    private static func buildAIRepairPrompt(
        game: GameItem,
        frameworkName: String,
        topLevelDetails: [String],
        findings: [CompatibilityFinding],
        runtimeError: String?,
        recentLogTail: String?
    ) -> String {
        let appVer = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let appBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let engineRule = engineSpecSummary(for: game.engineId)
        let findingLines = findings.map { "- [\($0.severity.rawValue.uppercased())] \($0.title)：\($0.detail)" }.joined(separator: "\n")
        let filesBlock = topLevelDetails.isEmpty ? "(目录为空或不可读)" : topLevelDetails.joined(separator: "\n")
        let errBlock = (runtimeError?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? runtimeError!
            : "(暂无启动报错；可能为黑屏、乱码、文字不显示或功能异常)"
        let logBlock: String = {
            if let tail = recentLogTail, !tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return sanitizePaths(tail)
            }
            let raw = LaunchDiagnostics.recentMemoryTail(maxLines: 36)
            return raw.isEmpty ? "(未捕获运行日志；建议在设置开启 Debug 调试模式后重试一次再导出)" : sanitizePaths(raw)
        }()

        return """
        我正在使用 iOS 原生视觉小说播放器 **AriaS (v\(appVer) Build \(appBuild))** 在 iPhone / iPad 上运行一款我合法持有的 PC 视觉小说，目前导入后无法正常游玩。请你作为视觉小说引擎与跨平台打包专家，严格根据下面提供的真实目录清单、引擎规范与诊断日志，帮我分析根因并给出**安全、可逆的 PC 目录整理 / 适配脚本**（PowerShell 或 Python，优先复制或改名副本，绝不破坏我原盘文件）。

        ## 1. 基本环境与识别信息
        - 作品名称：\(game.title)
        - 识别引擎：\(game.engineName) (`engineId=\(game.engineId)`, `framework=\(frameworkName)`, `mode=\(game.renderMode.rawValue)`)
        - 识别置信度：\(game.confidence)%
        - 入口文件：\(game.entryFile.isEmpty ? "(未指定)" : game.entryFile)
        - 当前文本编码设置：\(game.encoding.displayName) (`\(game.encoding.rawValue)`)
        - 运行平台：iOS \(UIDevice.current.systemVersion)（无越狱、无 JIT、**不能执行 Windows `.exe` / `.dll` 外挂挂钩**、文件系统区分大小写）

        ## 2. AriaS 对该引擎的目录与兼容规范
        \(engineRule)

        ## 3. AriaS 自动兼容体检结果
        \(findingLines)

        ## 4. 最近一次报错信息
        \(sanitizePaths(errBlock))

        ## 5. 游戏目录文件清单（已脱敏，最多前 64 项）
        ```text
        \(filesBlock)
        ```

        ## 6. 最近运行诊断日志尾部（已脱敏）
        ```text
        \(logBlock)
        ```

        ## 请你按以下顺序回答
        1. **先诚实判断可修复性**：明确告诉我这属于【A. 改目录结构/文件名/编码/去冗余文件即可解决】、【B. 依赖 Windows 加密壳 `.exe`/`.dll` 无法靠改目录直接解密（需换免壳版或原版语言）】还是【C. iOS 引擎本身缺失功能，需反馈开发者】。
        2. **若属于 A 类（可整理修复）**：列出具体要改/移/重命名/转换的文件清单，并给一段**带备份、零破坏、直接可在 Windows/macOS 运行**的整理脚本（以及导入 AriaS 后应选的文字编码/字体设置）。
        3. **不要编造不存在的文件名或引擎参数**；若还需要看某个具体配置文件内容（如 `Gameexe.ini`、`cmvs.cfg`、`config.tjs` 等），请直接点名让我发给你。
        """
    }

    private static func engineSpecSummary(for engineId: String) -> String {
        switch engineId {
        case "krkr":
            return "- KiriKiri2 / Z (`AriaSKrKr`)：根目录应直接包含 `data.xp3`（及补丁 `patch*.xp3` / `video.xp3` 等）或散包脚本 + `startup.tjs`；不支持 Windows 私有闭源 `.dll` 插件（已内置常见基础插件与 MotionPlayer 兼容）；若存在 Windows 壳 exe 仅作启动器可忽略，但外部 DLL 内存汉化钩子无法在 iOS 生效。"
        case "artemis":
            return "- Artemis (`AriaSArtemis`)：根目录需直接包含 `root.pfs`（或分卷 `root.pfs.000`+）或解包后的 `startup.ast` 与资源目录；避免中文路径乱码和未解压压缩包。"
        case "siglus", "reallive", "avg32", "uk2":
            return "- Siglus / RealLive (`AriaSSiglus`)：根目录需包含 `Scene.pck`（或 `Scene.chs`/`SceneZH.pck`）与 `Gameexe.dat`（或 `Gameexe.chs`/`GameexeZH.dat`/`Gameexe.ini`）及 `g00/`、`bgm/`、`wav/`、`koe/` 等资源目录；若为特殊魔改加密 key，可检查是否需要配套 `key.toml`。"
        case "ethornell":
            return "- BGI / Ethornell (`AriaSEthornell`)：根目录需保留原版 `*.arc` 归档及原版 `BGI.exe`（仅用于引擎静态读取 API 表，不执行）；若民间汉化封在 `BGI.chs.exe` + 加密 `data01098.arc` 内，iOS 无法执行壳 exe，只能用日文 `Shift-JIS` 编码读原版或使用免壳解包版。"
        case "fvp":
            return "- FVP / Favorite (`AriaSFVP`)：根目录需包含 `*.hcb` 剧本与 `*.bin` 资源封包；检查文件名编码与必要字体。"
        case "softpal":
            return "- SoftPAL (`AriaSSoftPAL`)：根目录需包含 `system.pac` / `*.pac` 或 `script.src` 与完整资源封包。"
        case "cmvs":
            return "- CMVS / CVNS (`AriaSCMVS`)：根目录需完整保留 `data/pack/script.cpz`、`data/pack/start.ps3`、`data/pack/*.cpz`、`cmvs.cfg`、`initial.cfg`、`key.cfg`；《天津罪》汉化整合包需保留 `Pk/Scripts.pk`、`Pk/Graphic.pk`、`Scriptspk.UPD`（以及可选步兵补丁 `Pk/Mosic.pk`）。"
        case "onscripter", "ons":
            return "- NScripter / ONScripter (`AriaSONS`)：根目录需包含 `0.txt` / `nscript.dat` / `nscr_sec.dat`、资源包 `arc.nsa`/`arc.sar` 及推荐自带 `default.ttf` 中文字体。"
        case "leaf":
            return "- Leaf / WA2 (`AriaSLeaf`)：根目录需完整保留 `*.pak`（如 `CK-GAL.PAK`、`BGM.PAK`、`SE.PAK`、`VOICE.PAK` 等）；建议确保无损坏分包且在本地存储读取。"
        case "catsystem2":
            return "- CatSystem2 (`AriaSUnified`)：根目录需保留原版 `*.int` 封包；**必须移除/改名汉化器遗留的重复备份文件（如 `scene.int.FWP`）**，否则会触发场景头校验冲突；避免符号链接。"
        case "renpy":
            return "- Ren'Py (`AriaSUnified`)：根目录需包含 `game/` 文件夹（内含 `.rpa` / `.rpyc` / `.rpy` 脚本与资源）；如字体缺字可检查 `game/gui.rpy` 或设置自定义 CJK 字体。"
        case "tyrano", "rpgmv", "rpgmz", "webgal":
            return "- Mode C Web 引擎 (`WKWebView`，`lilas-game://local/`)：根目录需直接包含入口 `index.html` 与 `data/` / `tyrano/` / `js/` / `game/` 等静态目录；注意 iOS APFS 区分大小写，不能依赖 Node.js / NW.js / Electron 本地模块（如 `require('fs')`）。"
        default:
            return "- 请确认游戏根目录直接包含核心剧本与资源封包（不要多层嵌套文件夹、不要留未解压的 .zip/.rar/.7z、不要包含指向外部的符号链接）。"
        }
    }

    static func sanitizePaths(_ text: String) -> String {
        // Strip Apple sandbox container UUIDs & Windows/macOS user home names before copying to AI
        var s = text
        let patterns: [(String, String)] = [
            (#"/var/mobile/Containers/Data/Application/[0-9A-Fa-f-]+/"#, "<AppData>/"),
            (#"/private/var/mobile/Containers/Data/Application/[0-9A-Fa-f-]+/"#, "<AppData>/"),
            (#"/var/containers/Bundle/Application/[0-9A-Fa-f-]+/"#, "<AppBundle>/"),
            (#"/private/var/containers/Bundle/Application/[0-9A-Fa-f-]+/"#, "<AppBundle>/"),
            (#"/Users/[^/\s]+/Library/Developer/CoreSimulator/Devices/[0-9A-Fa-f-]+/data/Containers/Data/Application/[0-9A-Fa-f-]+/"#, "<SimAppData>/"),
            (#"/Users/[^/\s]+/"#, "<UserHome>/"),
        ]
        for (pat, rep) in patterns {
            if let regex = try? NSRegularExpression(pattern: pat) {
                let range = NSRange(s.startIndex..<s.endIndex, in: s)
                s = regex.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: rep)
            }
        }
        return s
    }

    private static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// Interactive Compatibility Doctor & AI Repair Prompt sheet shown from GameDetailSheet or Player failure card.
struct CompatibilityDoctorSheet: View {
    @Binding var game: GameItem
    @ObservedObject var store: GameLibraryStore
    let runtimeError: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang
    @State private var report: CompatibilityCheckReport?
    @State private var copiedPrompt = false
    @State private var fixMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackdropView(accentColor: LilaSTheme.lilac)
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        if let report {
                            // Summary banner
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    Image(systemName: report.isLikelyFixableByAI ? "stethoscope" : "exclamationmark.shield.fill")
                                        .font(.title3.weight(.semibold))
                                        .foregroundStyle(report.isLikelyFixableByAI ? LilaSTheme.lilac : .orange)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(report.gameTitle)
                                            .font(.headline)
                                        Text("\(report.engineName) · \(report.frameworkName) · \(lang.t("已扫描")) \(report.totalEntriesScanned) \(lang.t("项"))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                if !report.isLikelyFixableByAI {
                                    Text(lang.t("提示：检测到可能属于 Windows 加密壳或引擎底层限制，AI 改包不一定能直接解决，建议同时查看下方原因说明。"))
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .lilasGlassCard(cornerRadius: 22)

                            if let fixMessage {
                                HStack(spacing: 8) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                    Text(fixMessage)
                                        .font(.caption.weight(.medium))
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .lilasGlassCard(cornerRadius: 16)
                            }

                            // Findings list
                            VStack(alignment: .leading, spacing: 12) {
                                Text(lang.t("自动体检结果"))
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 4)

                                ForEach(report.findings) { item in
                                    VStack(alignment: .leading, spacing: 8) {
                                        HStack(alignment: .top, spacing: 8) {
                                            Image(systemName: item.severity.iconName)
                                                .foregroundStyle(item.severity.tintColor)
                                                .padding(.top, 1)
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(item.title)
                                                    .font(.subheadline.weight(.semibold))
                                                Text(item.detail)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .lineSpacing(3)
                                            }
                                        }
                                        if let fix = item.quickFix {
                                            Button {
                                                applyQuickFix(fix)
                                            } label: {
                                                Label(fix.buttonTitle, systemImage: "wand.and.stars")
                                                    .font(.caption.weight(.semibold))
                                                    .padding(.horizontal, 12)
                                                    .padding(.vertical, 7)
                                                    .background(LilaSTheme.lilac.opacity(0.18), in: Capsule())
                                                    .foregroundStyle(LilaSTheme.lilac)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(14)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .lilasGlassCard(cornerRadius: 20)
                                }
                            }

                            // AI Repair Prompt Card
                            VStack(alignment: .leading, spacing: 10) {
                                Text(lang.t("AI 适配修复提示词（已自动脱敏）"))
                                    .font(.subheadline.weight(.semibold))
                                Text(lang.t("复制后直接发给任意 AI 助手（ChatGPT / Claude / DeepSeek 等），AI 会根据 AriaS 引擎规范、目录清单与日志为你生成安全的 PC 包整理方案。"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineSpacing(3)

                                HStack(spacing: 10) {
                                    Button {
                                        UIPasteboard.general.string = report.aiRepairPrompt
                                        LilaSHaptics.medium()
                                        copiedPrompt = true
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                                            copiedPrompt = false
                                        }
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: copiedPrompt ? "checkmark.circle.fill" : "doc.on.doc.fill")
                                            Text(copiedPrompt ? lang.t("已复制 AI 提示词") : lang.t("一键复制给 AI"))
                                                .font(.subheadline.weight(.semibold))
                                        }
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(
                                            LinearGradient(
                                                colors: [LilaSTheme.lilac, Color(red: 0.56, green: 0.36, blue: 0.88)],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            ),
                                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        )
                                    }
                                    .buttonStyle(ScalePressButtonStyle(pressedScale: 0.97))

                                    ShareLink(item: report.aiRepairPrompt) {
                                        Image(systemName: "square.and.arrow.up")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(LilaSTheme.lilac)
                                            .frame(width: 44, height: 44)
                                            .background(LilaSTheme.lilac.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    }
                                }

                                DisclosureGroup(lang.t("预览完整提示词内容")) {
                                    Text(report.aiRepairPrompt)
                                        .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.top, 8)
                                }
                                .font(.caption.weight(.medium))
                                .tint(LilaSTheme.lilac)
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .lilasGlassCard(cornerRadius: 22)
                        } else {
                            ProgressView(lang.t("正在体检游戏目录与诊断日志…"))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 48)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
                .lilasSoftScrollEdges()
            }
            .navigationTitle(lang.t("兼容体检与 AI 修复"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(lang.t("关闭")) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        runInspection()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                runInspection()
            }
        }
    }

    private func runInspection() {
        let currentGame = game
        let err = runtimeError
        Task.detached(priority: .userInitiated) {
            guard let resolved = await MainActor.run(body: { store.resolveGameURL(for: currentGame) }) else {
                let fallback = CompatibilityCheckReport(
                    gameTitle: currentGame.title,
                    engineId: currentGame.engineId,
                    engineName: currentGame.engineName,
                    frameworkName: EngineRegistry.frameworkName(for: currentGame.engineId) ?? "none",
                    renderModeLabel: currentGame.renderMode.label,
                    currentEncoding: currentGame.encoding,
                    runtimeError: err,
                    totalEntriesScanned: 0,
                    topLevelSnapshot: [],
                    findings: [
                        CompatibilityFinding(
                            id: "dir-unreadable",
                            severity: .blocker,
                            title: "无法访问游戏目录",
                            detail: "如果是「原地直玩」目录，系统授权可能已失效，请返回游戏库重新选择文件夹。"
                        )
                    ],
                    aiRepairPrompt: "无法访问游戏目录，请先在 AriaS 中重新授权或导入该游戏文件夹后再生成提示词。",
                    isLikelyFixableByAI: false
                )
                await MainActor.run { report = fallback }
                return
            }
            defer { resolved.stopScope() }
            let result = GameCompatibilityDoctor.inspect(
                game: currentGame,
                rootURL: resolved.url,
                runtimeError: err
            )
            await MainActor.run {
                report = result
            }
        }
    }

    private func applyQuickFix(_ fix: CompatibilityQuickFix) {
        LilaSHaptics.medium()
        switch fix {
        case .fixStartupTjs:
            store.fixStartupTjs(for: game)
            game.needsStartupTjs = false
            fixMessage = "已尝试补全 startup.tjs，请重新体检或直接启动验证。"
            runInspection()
        case .switchEncoding(let enc):
            game.encoding = enc
            store.updateGame(game)
            fixMessage = "已将此作品文字编码切换为 \(enc.displayName)。"
            runInspection()
        case .renameDuplicateFwp(let relPath):
            guard let resolved = store.resolveGameURL(for: game) else { return }
            defer { resolved.stopScope() }
            let src = resolved.url.appendingPathComponent(relPath)
            let dst = resolved.url.appendingPathComponent(relPath + ".bak")
            do {
                try FileManager.default.moveItem(at: src, to: dst)
                fixMessage = "已安全屏蔽重复备份 \(relPath) → \(relPath).bak。"
                runInspection()
            } catch {
                fixMessage = "屏蔽失败：\(error.localizedDescription)"
            }
        }
    }
}
