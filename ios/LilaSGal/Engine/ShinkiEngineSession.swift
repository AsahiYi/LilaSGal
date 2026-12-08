import Darwin
import Foundation
import os
import SwiftUI

// MARK: - Modal Dialog & Dynamic Core Menu Models

struct EngineModalButton: Identifiable {
    let id: UInt32
    let label: String
}

struct EngineModalPrompt: Identifiable {
    let id: UInt64
    let title: String
    let message: String
    let buttons: [EngineModalButton]

    /// [DSH-AUTO-MODAL 20261208] 是否为「提示类」弹窗（可自动确认）。
    /// 只认标题含 Information / 提示 / 情報，且正文不含 exception / 失败 / error 等字样，
    /// 避免把报错弹窗也吞掉。
    var isInformational: Bool {
        let lowerTitle = title.lowercased()
        let lowerMessage = message.lowercased()
        let infoHints = ["information", "提示", "情報", "情报"]
        let errorHints = ["exception", "失败", "error", "错误", "err:"]
        let titleHit = infoHints.contains { lowerTitle.contains($0) }
        let errorHit = errorHints.contains { lowerMessage.contains($0) }
        return titleHit && !errorHit
    }
}

struct EngineSessionMenuItem: Identifiable, Hashable {
    let control: UInt32
    let icon: UInt32
    let label: String

    var id: UInt32 { control }

    var systemImageName: String {
        switch Int32(icon) {
        case ShinkiEmuMENU_ICON_QUICK_SAVE: return "bolt.badge.a"
        case ShinkiEmuMENU_ICON_QUICK_LOAD: return "arrow.counterclockwise.circle"
        case ShinkiEmuMENU_ICON_SAVE: return "square.and.arrow.down"
        case ShinkiEmuMENU_ICON_LOAD: return "folder"
        case ShinkiEmuMENU_ICON_AUTO: return "play.circle"
        case ShinkiEmuMENU_ICON_SKIP: return "forward.fill"
        case ShinkiEmuMENU_ICON_BACKLOG: return "text.justify.left"
        case ShinkiEmuMENU_ICON_SETTINGS: return "gearshape"
        default: return "sparkles"
        }
    }
}

enum FramePollOutcome {
    case ready
    case unchanged
    case pending
}

// MARK: - Core Declared Configuration Schema (Parsed from CoreApi.describe)

private struct DeclaredConfigField {
    let id: String
    let valueKind: UInt32
    let flags: UInt32
    let choices: [String]
}

// MARK: - Loaded Dynamic Framework Cache (Process-Resident)

private final class LoadedShinkiCore {
    let frameworkName: String
    let dlHandle: UnsafeMutableRawPointer
    let api: UnsafePointer<ShinkiEmuCoreApi>
    var moduleOwner: ShinkiEmuModuleOwner?
    var configFields: [DeclaredConfigField] = []
    var menuItems: [EngineSessionMenuItem] = []

    init(frameworkName: String, dlHandle: UnsafeMutableRawPointer, api: UnsafePointer<ShinkiEmuCoreApi>) {
        self.frameworkName = frameworkName
        self.dlHandle = dlHandle
        self.api = api
    }
}

private enum ShinkiCoreLoader {
    private static let lock = NSLock()
    private static let logLock = NSLock()
    private static var loaded: [String: LoadedShinkiCore] = [:]
    private static let logger = Logger(subsystem: "com.lilasgal.app", category: "ShinkiCore")
    private static var logCounter: Int = 0

    private static let diagEmit: @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<ShinkiEmuLogRecord>?) -> Void = { _, recordPtr in
        guard let record = recordPtr?.pointee else { return }
        let msg = ShinkiCoreLoader.decodeBytes(record.message)
        if msg.isEmpty { return }
        let target = ShinkiCoreLoader.decodeBytes(record.target)
        let prefix = target.isEmpty ? "core" : target
        switch record.level {
        case UInt32(ShinkiEmuLOG_ERROR):
            ShinkiCoreLoader.logger.error("[\(prefix, privacy: .public)] \(msg, privacy: .public)")
            LaunchDiagnostics.log("[ERR][\(prefix)] \(msg)")
        case UInt32(ShinkiEmuLOG_WARN):
            ShinkiCoreLoader.logger.warning("[\(prefix, privacy: .public)] \(msg, privacy: .public)")
            LaunchDiagnostics.log("[WARN][\(prefix)] \(msg)")
        default:
            ShinkiCoreLoader.logger.info("[\(prefix, privacy: .public)] \(msg, privacy: .public)")
            let isImportant = msg.contains("SHINKI_EMU_") || msg.contains("KRKR_")
            let isAutoPathNoise = msg.contains("Rebuilding Auto Path Table") || msg.contains("file(s) activated.")
            if isAutoPathNoise && !isImportant {
                return
            }
            var shouldRecord = isImportant
            if !shouldRecord {
                ShinkiCoreLoader.logLock.lock()
                if ShinkiCoreLoader.logCounter < 1200 {
                    ShinkiCoreLoader.logCounter += 1
                    shouldRecord = true
                }
                ShinkiCoreLoader.logLock.unlock()
            }
            if shouldRecord {
                LaunchDiagnostics.log("[INFO][\(prefix)] \(msg)")
            }
        }
    }

    private static let diagFlush: @convention(c) (UnsafeMutableRawPointer?) -> Void = { _ in }

    /// Process-lifetime diagnostics sink storage, strictly satisfying Shinki ABI v3
    /// ("sink storage lives until process exit").
    private static let persistentDiagnosticsPtr: UnsafePointer<ShinkiEmuDiagnostics> = {
        let ptr = UnsafeMutablePointer<ShinkiEmuDiagnostics>.allocate(capacity: 1)
        ptr.initialize(to: ShinkiEmuDiagnostics(
            header: ShinkiEmuHeader(
                size: UInt32(MemoryLayout<ShinkiEmuDiagnostics>.size),
                version: UInt32(ShinkiEmuABI_VERSION)
            ),
            context: nil,
            emit: diagEmit,
            flush: diagFlush
        ))
        return UnsafePointer(ptr)
    }()

    static func decodeBytes(_ b: ShinkiEmuBytes) -> String {
        guard let ptr = b.data, b.len > 0 else { return "" }
        let buf = UnsafeBufferPointer(start: ptr, count: b.len)
        return String(decoding: buf, as: UTF8.self)
    }

    /// [DSH-PATCH-25 20261208 · DSH/苏苏]
    /// teardown 失败后 native 的 `runtime_poisoned` 会被永久置位，之后 open() 恒返回
    /// KRKR_PREVIOUS_TEARDOWN_FAILED（status=3），只能重启 App 才能再开游戏。
    /// 该标志是 framework 内的 static，Swift 无法直接清零 —— 卸载 framework，让下一次
    /// dlopen 重新初始化静态区，等价一次「软重启」。只在失败路径调用，正常路径零代价。
    static func evictAll() {
        lock.lock(); defer { lock.unlock() }
        guard !loaded.isEmpty else { return }
        for (name, core) in loaded {
            let rc = dlclose(core.dlHandle)
            // [DSH-PATCH-25c] rc==0 表示引用计数归零、镜像已卸载（framework 内 static 会重置）；
            // rc!=0 说明仍有引用，镜像还在内存里，runtime_poisoned 之类 static 不会被清掉。
            LaunchDiagnostics.log("[DSH-PATCH-25c] evict resident core: \(name) dlclose_rc=\(rc)")
        }
        loaded.removeAll()
    }

    static func load(frameworkName: String, binaryURL: URL) throws -> LoadedShinkiCore {
        lock.lock()
        defer { lock.unlock() }
        logLock.lock()
        logCounter = 0
        logLock.unlock()

        if let existing = loaded[frameworkName] {
            LaunchDiagnostics.log("Reuse resident core: \(frameworkName)")
            return existing
        }

        let exists = FileManager.default.fileExists(atPath: binaryURL.path)
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: binaryURL.path)[.size] as? NSNumber)?.int64Value ?? -1
        LaunchDiagnostics.log("Step 1/5 dlopen path=\(binaryURL.path) exists=\(exists) bytes=\(fileSize)")

        var openedHandle = dlopen(binaryURL.path, RTLD_NOW | RTLD_LOCAL)
        var firstError: String?
        if openedHandle == nil {
            firstError = dlerror().map { String(cString: $0) } ?? "unknown dlopen failure"
            let rpathCandidate = "@rpath/\(frameworkName).framework/\(frameworkName)"
            LaunchDiagnostics.log("Primary dlopen failed (\(firstError ?? "")), trying \(rpathCandidate)")
            openedHandle = dlopen(rpathCandidate, RTLD_NOW | RTLD_LOCAL)
        }

        guard let handle = openedHandle else {
            let secondError = dlerror().map { String(cString: $0) } ?? firstError ?? "unknown dlopen failure"
            LaunchDiagnostics.log("dlopen FAILED: \(secondError)")
            throw NSError(
                domain: "LilaSGal.Engine",
                code: -100,
                userInfo: [NSLocalizedDescriptionKey: "无法加载引擎框架 \(frameworkName).framework：\(secondError)"]
            )
        }
        LaunchDiagnostics.log("Step 2/5 dlopen OK -> dlsym(shinki_emu_query)")
        KrKr2IOSCompatibilityShim.applyAfterDlopen(frameworkName: frameworkName)

        guard let sym = dlsym(handle, "shinki_emu_query") else {
            let reason = dlerror().map { String(cString: $0) } ?? "missing shinki_emu_query"
            LaunchDiagnostics.log("dlsym FAILED: \(reason)")
            throw NSError(
                domain: "LilaSGal.Engine",
                code: -101,
                userInfo: [NSLocalizedDescriptionKey: "引擎框架缺少 shinki_emu_query 入口：\(reason)"]
            )
        }

        typealias QueryFn = @convention(c) (UInt32, UnsafeMutablePointer<UnsafePointer<ShinkiEmuCoreApi>?>?) -> ShinkiEmuStatus
        let queryFn = unsafeBitCast(sym, to: QueryFn.self)

        var apiPtr: UnsafePointer<ShinkiEmuCoreApi>?
        let status = queryFn(UInt32(ShinkiEmuABI_VERSION), &apiPtr)
        guard status == ShinkiEmuOK, let api = apiPtr else {
            LaunchDiagnostics.log("shinki_emu_query FAILED status=\(status)")
            throw NSError(
                domain: "LilaSGal.Engine",
                code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: "引擎 ABI v\(ShinkiEmuABI_VERSION) 协商失败（状态码 \(status)）"]
            )
        }
        LaunchDiagnostics.log("Step 3/5 query OK -> initialize")

        let core = LoadedShinkiCore(frameworkName: frameworkName, dlHandle: handle, api: api)
        if let initFn = api.pointee.initialize {
            var err = ShinkiEmuError()
            let initStatus = initFn(persistentDiagnosticsPtr, &err)
            if initStatus != ShinkiEmuOK && initStatus != ShinkiEmuINVALID_STATE {
                let errText = formatShinkiError(err, status: initStatus)
                LaunchDiagnostics.log("initialize FAILED: \(errText)")
                throw NSError(
                    domain: "LilaSGal.Engine",
                    code: Int(initStatus),
                    userInfo: [NSLocalizedDescriptionKey: "引擎初始化失败：\(errText)"]
                )
            }
        }
        LaunchDiagnostics.log("Step 4/5 initialize OK -> describe & extensions")

        // Inspect optional CoreApi.describe schema so we only pass supported configuration fields.
        if let describeFn = api.pointee.describe {
            var desc = ShinkiEmuDescriptor()
            desc.header = ShinkiEmuHeader(
                size: UInt32(MemoryLayout<ShinkiEmuDescriptor>.size),
                version: UInt32(ShinkiEmuABI_VERSION)
            )
            var err = ShinkiEmuError()
            if describeFn(&desc, &err) == ShinkiEmuOK,
               let cfgPtr = desc.configuration,
               desc.configuration_count > 0 {
                let count = min(desc.configuration_count, Int(ShinkiEmuMAX_CONFIG_FIELDS))
                var parsed: [DeclaredConfigField] = []
                for i in 0..<count {
                    let f = cfgPtr[i]
                    let fieldId = decodeBytes(f.id)
                    var choiceList: [String] = []
                    if let cPtr = f.choices, f.choice_count > 0 {
                        let cCount = min(f.choice_count, 64)
                        for j in 0..<cCount {
                            choiceList.append(decodeBytes(cPtr[j]))
                        }
                    }
                    parsed.append(DeclaredConfigField(
                        id: fieldId,
                        valueKind: f.default_value.kind,
                        flags: f.flags,
                        choices: choiceList
                    ))
                }
                core.configFields = parsed
            }
        }

        // Discover optional cross-session module owner extension ("shinki.emu.module_owner" v1).
        if let extFn = api.pointee.extension {
            let ownerExtName = Array("shinki.emu.module_owner".utf8)
            var rawOwnerTable: UnsafeRawPointer?
            let ownerStatus = ownerExtName.withUnsafeBufferPointer { buf in
                extFn(ShinkiEmuBytes(data: buf.baseAddress, len: buf.count), UInt32(ShinkiEmuMODULE_OWNER_VERSION), &rawOwnerTable)
            }
            if ownerStatus == ShinkiEmuOK, let tablePtr = rawOwnerTable {
                let ownerApi = tablePtr.assumingMemoryBound(to: ShinkiEmuModuleOwnerApi.self).pointee
                if let createOwner = ownerApi.create {
                    var ownerHandle: ShinkiEmuModuleOwner?
                    var ownerErr = ShinkiEmuError()
                    if createOwner(&ownerHandle, &ownerErr) == ShinkiEmuOK, let validOwner = ownerHandle {
                        core.moduleOwner = validOwner
                    }
                }
            }

            // Discover optional core-defined in-game menu ("shinki.emu.session_menu" v1).
            let menuExtName = Array("shinki.emu.session_menu".utf8)
            var rawMenuTable: UnsafeRawPointer?
            let menuStatus = menuExtName.withUnsafeBufferPointer { buf in
                extFn(ShinkiEmuBytes(data: buf.baseAddress, len: buf.count), UInt32(ShinkiEmuSESSION_MENU_VERSION), &rawMenuTable)
            }
            if menuStatus == ShinkiEmuOK, let tablePtr = rawMenuTable {
                let menuApi = tablePtr.assumingMemoryBound(to: ShinkiEmuSessionMenuApi.self).pointee
                if let itemsPtr = menuApi.items, menuApi.count > 0 {
                    let count = min(menuApi.count, Int(ShinkiEmuSESSION_MENU_MAX_ITEMS))
                    var items: [EngineSessionMenuItem] = []
                    for i in 0..<count {
                        let rawItem = itemsPtr[i]
                        let label = decodeBytes(rawItem.label)
                        if !label.isEmpty {
                            items.append(EngineSessionMenuItem(
                                control: rawItem.control,
                                icon: rawItem.icon,
                                label: label
                            ))
                        }
                    }
                    core.menuItems = items
                }
            }
        }

        loaded[frameworkName] = core
        return core
    }
}

func formatShinkiError(_ err: ShinkiEmuError, status: ShinkiEmuStatus) -> String {
    let codeStr: String = withUnsafeBytes(of: err.code) { raw in
        let count = min(Int(err.code_len), raw.count)
        guard count > 0, let base = raw.baseAddress else { return "" }
        let bytes = UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt8.self), count: count)
        return String(decoding: bytes, as: UTF8.self)
    }
    let msgStr: String = withUnsafeBytes(of: err.message) { raw in
        let count = min(Int(err.message_len), raw.count)
        guard count > 0, let base = raw.baseAddress else { return "" }
        let bytes = UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt8.self), count: count)
        return String(decoding: bytes, as: UTF8.self)
    }
    if !msgStr.isEmpty && !codeStr.isEmpty {
        return "[\(codeStr)] \(msgStr)"
    }
    if !msgStr.isEmpty { return msgStr }
    if !codeStr.isEmpty { return codeStr }
    return "status=\(status)"
}

// MARK: - Thread-Safe Callback Bridge Box

private final class SessionCallbackBox {
    private let stateLock = NSLock()
    private var cancelled: Bool = false
    private var activeModalSem: DispatchSemaphore?
    private var activeModalChoice: UInt32?
    private var activeModalCancelled: Bool = false
    private var drawableWidth: UInt32 = 1280
    private var drawableHeight: UInt32 = 720

    var onTitleChanged: ((String) -> Void)?
    var onModalRequested: ((EngineModalPrompt) -> Void)?
    var onModalDismissed: (() -> Void)?

    func updateViewport(width: UInt32, height: UInt32) {
        stateLock.lock()
        drawableWidth = max(1, width)
        drawableHeight = max(1, height)
        stateLock.unlock()
    }

    var isCancelled: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return cancelled
    }

    func markCancelled() {
        stateLock.lock()
        cancelled = true
        activeModalCancelled = true
        let sem = activeModalSem
        stateLock.unlock()
        sem?.signal()
    }

    func invalidateModals() {
        stateLock.lock()
        activeModalCancelled = true
        let sem = activeModalSem
        stateLock.unlock()
        sem?.signal()
        onModalDismissed?()
    }

    func resolveModal(buttonId: UInt32) {
        stateLock.lock()
        activeModalChoice = buttonId
        let sem = activeModalSem
        stateLock.unlock()
        sem?.signal()
    }

    func handleWindowRequest(
        _ req: ShinkiEmuWindowRequest,
        result: UnsafeMutablePointer<ShinkiEmuWindowResult>?
    ) -> ShinkiEmuStatus {
        stateLock.lock()
        let curW = drawableWidth
        let curH = drawableHeight
        stateLock.unlock()

        switch Int32(req.kind) {
        case ShinkiEmuWINDOW_TITLE:
            let title = ShinkiCoreLoader.decodeBytes(req.text)
            if !title.isEmpty {
                onTitleChanged?(title)
            }
            return ShinkiEmuOK

        case ShinkiEmuWINDOW_FULLSCREEN:
            result?.pointee.fullscreen = UInt32(ShinkiEmuFULLSCREEN_BORDERLESS)
            result?.pointee.valid_fields = UInt32(ShinkiEmuWINDOW_RESULT_MODE)
            return ShinkiEmuOK

        case ShinkiEmuWINDOW_QUERY_STATE:
            result?.pointee.width = curW
            result?.pointee.height = curH
            result?.pointee.fullscreen = UInt32(ShinkiEmuFULLSCREEN_BORDERLESS)
            result?.pointee.visible = 1
            result?.pointee.minimized = 0
            result?.pointee.valid_fields = UInt32(
                ShinkiEmuWINDOW_RESULT_SIZE
                    | ShinkiEmuWINDOW_RESULT_MODE
                    | ShinkiEmuWINDOW_RESULT_VISIBILITY
                    | ShinkiEmuWINDOW_RESULT_MINIMIZED
            )
            return ShinkiEmuOK

        case ShinkiEmuWINDOW_SIZE:
            result?.pointee.width = curW
            result?.pointee.height = curH
            result?.pointee.valid_fields = UInt32(ShinkiEmuWINDOW_RESULT_SIZE)
            return ShinkiEmuOK

        case ShinkiEmuWINDOW_VISIBILITY:
            result?.pointee.visible = 1
            result?.pointee.valid_fields = UInt32(ShinkiEmuWINDOW_RESULT_VISIBILITY)
            return ShinkiEmuOK

        case ShinkiEmuWINDOW_MINIMIZED:
            result?.pointee.minimized = 0
            result?.pointee.valid_fields = UInt32(ShinkiEmuWINDOW_RESULT_MINIMIZED)
            return ShinkiEmuOK

        case ShinkiEmuWINDOW_POSITION, ShinkiEmuWINDOW_POINTER, ShinkiEmuWINDOW_ICON:
            result?.pointee.valid_fields = 0
            return ShinkiEmuOK

        case ShinkiEmuWINDOW_MODAL:
            if isCancelled { return ShinkiEmuCANCELLED }
            let caption = ShinkiCoreLoader.decodeBytes(req.caption)
            let message = ShinkiCoreLoader.decodeBytes(req.text)
            var buttons: [EngineModalButton] = []
            if let btnPtr = req.buttons, req.button_count > 0 {
                let count = min(req.button_count, Int(ShinkiEmuMAX_MODAL_BUTTONS))
                for i in 0..<count {
                    let b = btnPtr[i]
                    let label = ShinkiCoreLoader.decodeBytes(b.label)
                    buttons.append(EngineModalButton(id: b.id, label: label.isEmpty ? "确定" : label))
                }
            }
            if buttons.isEmpty {
                buttons.append(EngineModalButton(id: 0, label: "确定"))
            }

            let sem = DispatchSemaphore(value: 0)
            stateLock.lock()
            if cancelled {
                stateLock.unlock()
                return ShinkiEmuCANCELLED
            }
            activeModalSem = sem
            activeModalChoice = nil
            activeModalCancelled = false
            stateLock.unlock()

            let prompt = EngineModalPrompt(
                id: req.request_id,
                title: caption.isEmpty ? "游戏提示" : caption,
                message: message,
                buttons: buttons
            )
            onModalRequested?(prompt)
            sem.wait()

            stateLock.lock()
            let wasCancelled = cancelled || activeModalCancelled
            let chosen = activeModalChoice
            activeModalSem = nil
            stateLock.unlock()

            onModalDismissed?()
            if wasCancelled || chosen == nil {
                return ShinkiEmuCANCELLED
            }
            result?.pointee.selected_button = chosen!
            result?.pointee.valid_fields = UInt32(ShinkiEmuWINDOW_RESULT_MODAL)
            return ShinkiEmuOK

        default:
            return ShinkiEmuUNSUPPORTED
        }
    }
}

private func shinkiIsCancelledCallback(_ ctx: UnsafeMutableRawPointer?, _ epoch: UInt64) -> UInt32 {
    guard let ctx else { return 1 }
    let box = Unmanaged<SessionCallbackBox>.fromOpaque(ctx).takeUnretainedValue()
    return box.isCancelled ? 1 : 0
}

private func shinkiWindowRequestCallback(
    _ ctx: UnsafeMutableRawPointer?,
    _ req: UnsafePointer<ShinkiEmuWindowRequest>?,
    _ result: UnsafeMutablePointer<ShinkiEmuWindowResult>?,
    _ err: UnsafeMutablePointer<ShinkiEmuError>?
) -> ShinkiEmuStatus {
    guard let ctx, let req else { return ShinkiEmuINVALID_ARGUMENT }
    let box = Unmanaged<SessionCallbackBox>.fromOpaque(ctx).takeUnretainedValue()
    return box.handleWindowRequest(req.pointee, result: result)
}

private func shinkiWindowInvalidateCallback(_ ctx: UnsafeMutableRawPointer?, _ sessionEpoch: UInt64, _ contextEpoch: UInt64) {
    guard let ctx else { return }
    let box = Unmanaged<SessionCallbackBox>.fromOpaque(ctx).takeUnretainedValue()
    box.invalidateModals()
}

// MARK: - Live Playable Shinki ABI v3 Session Controller

enum EngineSessionPhase: Equatable {
    case idle
    case loading(String)
    case running
    case paused
    case finished
    case failed(String)
}

final class ShinkiEngineSession: ObservableObject {
    @Published var phase: EngineSessionPhase = .idle
    @Published var windowTitle: String = ""
    @Published var activeModal: EngineModalPrompt? = nil
    @Published var rasterSize: CGSize = .zero
    @Published var coreMenuItems: [EngineSessionMenuItem] = []

    private let engineQueue = DispatchQueue(label: "com.lilasgal.shinki.engine", qos: .userInteractive)
    private let stateLock = NSLock()
    /// Serializes all ordinary `ShinkiEmuCoreApi` calls (`frame`, `input`, `control`, `close`)
    /// per ABI v3 contract without ever blocking the main thread during `draw(in:)`.
    private let apiCallLock = NSLock()

    private var api: UnsafePointer<ShinkiEmuCoreApi>?
    private var sessionHandle: ShinkiEmuSession?
    private var sessionEpoch: UInt64 = 1
    private var lastFrameIdentity = ShinkiEmuFrameIdentity(session_epoch: 0, output_epoch: 0, generation: 0)
    private var currentWindowState = ShinkiEmuWindowState(
        drawable_width: 1280,
        drawable_height: 720,
        scale_factor: 3.0,
        focused: 1,
        suspended: 0
    )
    private var callbackBox: SessionCallbackBox?
    private var retainedBoxPtr: UnsafeMutableRawPointer?
    private var isClosing: Bool = false
    private var uploadedFrameCount: UInt64 = 0
    private var hasLoggedNonBlackFrame: Bool = false
    private var inputErrorLogCount: Int = 0
    private var lastReportedTerminalState: UInt32 = 0

    private static var nextEpochCounter: UInt64 = 1

    func start(
        gameTitle: String = "",
        engineId: String = "",
        frameworkName: String,
        binaryURL: URL,
        gameRootURL: URL,
        drawableSize: CGSize,
        scaleFactor: CGFloat,
        encoding: TextEncodingOption = .gbk,
        customFontPath: String? = nil
    ) {
        let initialWidth = UInt32(max(320, Int(drawableSize.width)))
        let initialHeight = UInt32(max(240, Int(drawableSize.height)))
        let scale = max(1.0, Double(scaleFactor))

        LaunchDiagnostics.beginLaunchSession(
            gameTitle: gameTitle.isEmpty ? gameRootURL.lastPathComponent : gameTitle,
            engineId: engineId,
            frameworkName: frameworkName,
            gamePath: gameRootURL.path
        )

        DispatchQueue.main.async {
            self.phase = .loading("正在启动 \(frameworkName) 引擎…")
        }

        let box = SessionCallbackBox()
        box.updateViewport(width: initialWidth, height: initialHeight)
        box.onTitleChanged = { [weak self] newTitle in
            DispatchQueue.main.async {
                self?.windowTitle = newTitle
            }
        }
        box.onModalRequested = { [weak self] prompt in
            DispatchQueue.main.async {
                self?.activeModal = prompt
            }
        }
        box.onModalDismissed = { [weak self] in
            DispatchQueue.main.async {
                self?.activeModal = nil
            }
        }

        stateLock.lock()
        ShinkiEngineSession.nextEpochCounter += 1
        let epoch = ShinkiEngineSession.nextEpochCounter
        self.sessionEpoch = epoch
        self.isClosing = false
        self.uploadedFrameCount = 0
        self.hasLoggedNonBlackFrame = false
        self.inputErrorLogCount = 0
        self.lastReportedTerminalState = 0
        self.callbackBox = box
        let rawCtx = Unmanaged.passRetained(box).toOpaque()
        self.retainedBoxPtr = rawCtx
        self.currentWindowState = ShinkiEmuWindowState(
            drawable_width: initialWidth,
            drawable_height: initialHeight,
            scale_factor: scale,
            focused: 1,
            suspended: 0
        )
        stateLock.unlock()

        // Run core loading & open() on a dedicated 8 MB stack thread rather than GCD's 512 KB stack.
        let bootThread = Thread { [weak self] in
            guard let self else { return }
            do {
                let loadedCore = try ShinkiCoreLoader.load(frameworkName: frameworkName, binaryURL: binaryURL)
                let loadedApi = loadedCore.api
                guard let openFn = loadedApi.pointee.open else {
                    throw NSError(domain: "LilaSGal.Engine", code: -102, userInfo: [NSLocalizedDescriptionKey: "引擎未实现 open 接口"])
                }

                // Match user encoding & font ONLY against fields explicitly declared by CoreApi.describe().
                let matchedConfigPairs = self.buildMatchedConfigPairs(
                    schema: loadedCore.configFields,
                    encoding: encoding,
                    customFontPath: customFontPath
                )
                LaunchDiagnostics.log("Step 5/5 open() start configCount=\(matchedConfigPairs.count) drawable=\(initialWidth)x\(initialHeight)@\(scale)")

                let pathUTF8 = Array(gameRootURL.path.utf8)
                var openResult = ShinkiEmuOpenResult()
                var err = ShinkiEmuError()

                let status: ShinkiEmuStatus = self.withConfigEntries(matchedConfigPairs) { cfgPtr, cfgCount in
                    pathUTF8.withUnsafeBufferPointer { pathBuf in
                        var req = ShinkiEmuOpenRequest()
                        req.header = ShinkiEmuHeader(
                            size: UInt32(MemoryLayout<ShinkiEmuOpenRequest>.size),
                            version: UInt32(ShinkiEmuABI_VERSION)
                        )
                        req.game_path = ShinkiEmuBytes(data: pathBuf.baseAddress, len: pathBuf.count)
                        req.session_epoch = epoch
                        req.configuration = cfgPtr
                        req.configuration_count = cfgCount
                        req.window = ShinkiEmuWindowState(
                            drawable_width: initialWidth,
                            drawable_height: initialHeight,
                            scale_factor: scale,
                            focused: 1,
                            suspended: 0
                        )
                        req.host.header = ShinkiEmuHeader(
                            size: UInt32(MemoryLayout<ShinkiEmuHostServices>.size),
                            version: UInt32(ShinkiEmuABI_VERSION)
                        )
                        req.host.cancellation = ShinkiEmuCancellationService(
                            context: rawCtx,
                            is_cancelled: shinkiIsCancelledCallback
                        )
                        req.host.window = ShinkiEmuWindowService(
                            context: rawCtx,
                            request: shinkiWindowRequestCallback,
                            invalidate: shinkiWindowInvalidateCallback
                        )
                        req.module_owner = loadedCore.moduleOwner
                        req.render_extent = ShinkiEmuExtent(width: 0, height: 0)
                        return openFn(&req, &openResult, &err)
                    }
                }

                if status != ShinkiEmuOK || openResult.session == nil {
                    let msg = formatShinkiError(err, status: status)
                    LaunchDiagnostics.log("open() FAILED status=\(status) msg=\(msg)")
                    self.releaseRetainedBoxIfUnopened()
                    DispatchQueue.main.async {
                        if box.isCancelled {
                            self.phase = .finished
                        } else {
                            self.phase = .failed("启动失败：\(msg)")
                        }
                    }
                    return
                }

                LaunchDiagnostics.log("open() OK raster=\(openResult.surface.raster.width)x\(openResult.surface.raster.height) stride=\(openResult.surface.stride) fmt=\(openResult.surface.pixel_format)")

                self.stateLock.lock()
                let cancelledDuringOpen = self.isClosing || box.isCancelled
                if !cancelledDuringOpen {
                    self.api = loadedApi
                    self.sessionHandle = openResult.session
                    self.lastFrameIdentity = ShinkiEmuFrameIdentity(
                        session_epoch: epoch,
                        output_epoch: openResult.output_epoch,
                        generation: 0
                    )
                }
                self.stateLock.unlock()

                if cancelledDuringOpen {
                    loadedApi.pointee.cancel?(openResult.session)
                    var closeErr = ShinkiEmuError()
                    _ = loadedApi.pointee.close?(openResult.session, &closeErr)
                    self.releaseRetainedBoxIfUnopened()
                    return
                }

                let initialRaster = CGSize(
                    width: CGFloat(openResult.surface.raster.width),
                    height: CGFloat(openResult.surface.raster.height)
                )
                let menuItems = loadedCore.menuItems
                DispatchQueue.main.async {
                    self.rasterSize = initialRaster
                    self.coreMenuItems = menuItems
                    self.phase = .running
                }
            } catch {
                LaunchDiagnostics.log("Boot exception: \(error.localizedDescription)")
                self.releaseRetainedBoxIfUnopened()
                DispatchQueue.main.async {
                    self.phase = .failed(error.localizedDescription)
                }
            }
        }
        bootThread.name = "com.lilasgal.shinki.boot"
        bootThread.qualityOfService = .userInteractive
        bootThread.stackSize = 8 * 1024 * 1024
        bootThread.start()
    }

    /// Called on every MTKView frame to pull the latest immutable CPU frame lease
    /// and upload it into the Metal GPU texture, releasing the lease immediately afterward.
    @discardableResult
    func pollAndUploadFrame(into renderer: MetalFrameRenderer) -> FramePollOutcome {
        guard apiCallLock.try() else { return .unchanged }
        defer { apiCallLock.unlock() }

        stateLock.lock()
        guard !isClosing, let api = self.api, let handle = self.sessionHandle else {
            stateLock.unlock()
            return .pending
        }
        let knownIdentity = self.lastFrameIdentity
        stateLock.unlock()

        // Poll session lifecycle state so runtime failures or in-game exits surface promptly.
        if let stateFn = api.pointee.state {
            var sessionState = ShinkiEmuSessionState()
            var stateErr = ShinkiEmuError()
            if stateFn(handle, &sessionState, &stateErr) == ShinkiEmuOK {
                if sessionState.state == UInt32(ShinkiEmuSESSION_FAILED) {
                    var shouldReport = false
                    stateLock.lock()
                    if self.lastReportedTerminalState != UInt32(ShinkiEmuSESSION_FAILED) {
                        self.lastReportedTerminalState = UInt32(ShinkiEmuSESSION_FAILED)
                        shouldReport = true
                    }
                    stateLock.unlock()
                    if shouldReport {
                        let errMsg = formatShinkiError(sessionState.error, status: ShinkiEmuCORE_ERROR)
                        LaunchDiagnostics.log("Session state -> FAILED: \(errMsg)")
                        DispatchQueue.main.async {
                            self.phase = .failed("引擎运行异常：\(errMsg)")
                        }
                    }
                    return .pending
                } else if sessionState.state == UInt32(ShinkiEmuSESSION_FINISHED) {
                    var shouldReport = false
                    stateLock.lock()
                    if self.lastReportedTerminalState != UInt32(ShinkiEmuSESSION_FINISHED) {
                        self.lastReportedTerminalState = UInt32(ShinkiEmuSESSION_FINISHED)
                        shouldReport = true
                    }
                    stateLock.unlock()
                    if shouldReport {
                        LaunchDiagnostics.log("Session state -> FINISHED")
                        DispatchQueue.main.async {
                            self.phase = .finished
                        }
                    }
                    return .pending
                }
            }
        }

        guard let frameFn = api.pointee.frame else { return .pending }
        var surface = ShinkiEmuFrameSurface()
        var err = ShinkiEmuError()
        let status = frameFn(handle, knownIdentity, &surface, &err)

        guard status == ShinkiEmuOK else { return .pending }
        if surface.state == UInt32(ShinkiEmuFRAME_UNCHANGED) {
            return .unchanged
        }
        guard surface.state == UInt32(ShinkiEmuFRAME_READY),
              let pixelPtr = surface.cpu.pixels.data,
              surface.info.raster.width > 0,
              surface.info.raster.height > 0 else {
            if let releaseFn = surface.cpu.release {
                releaseFn(surface.cpu.owner)
            }
            return .pending
        }

        defer {
            if let releaseFn = surface.cpu.release {
                releaseFn(surface.cpu.owner)
            }
        }

        let width = Int(surface.info.raster.width)
        let height = Int(surface.info.raster.height)
        let stride = max(Int(surface.info.stride), width * 4)
        let requiredBytes = stride * height
        guard width > 0, height > 0, width <= 8192, height <= 8192,
              surface.cpu.pixels.len >= requiredBytes else {
            return .pending
        }

        let isBGRA = (surface.info.pixel_format == UInt32(ShinkiEmuPIXEL_BGRA8))
        let forceOpaque = (surface.info.alpha == UInt32(ShinkiEmuALPHA_IGNORED) || surface.info.alpha == UInt32(ShinkiEmuALPHA_OPAQUE))
        let flipY = (surface.info.rows == UInt32(ShinkiEmuROWS_BOTTOM_UP))

        renderer.uploadFrame(
            pixels: pixelPtr,
            width: width,
            height: height,
            strideBytes: stride,
            isBGRA: isBGRA,
            forceOpaque: forceOpaque,
            flipY: flipY
        )

        var frameIndex: UInt64 = 0
        var needNonBlackProbe = false
        stateLock.lock()
        self.lastFrameIdentity = surface.identity
        self.uploadedFrameCount += 1
        frameIndex = self.uploadedFrameCount
        needNonBlackProbe = !self.hasLoggedNonBlackFrame
        stateLock.unlock()
        let isScheduledSample = (frameIndex <= 10 || frameIndex == 30 || frameIndex == 60)
        if isScheduledSample || needNonBlackProbe {
            let stats = Self.sampleFramePixels(
                pixels: pixelPtr,
                width: width,
                height: height,
                strideBytes: stride,
                totalBytes: surface.cpu.pixels.len
            )
            var isFirstNonBlack = false
            if stats.nonBlack > 0 && needNonBlackProbe {
                stateLock.lock()
                if !self.hasLoggedNonBlackFrame {
                    self.hasLoggedNonBlackFrame = true
                    isFirstNonBlack = true
                }
                stateLock.unlock()
            }
            if isFirstNonBlack {
                LaunchDiagnostics.log(
                    "Metal FIRST NON-BLACK frame #\(frameIndex) gen=\(surface.identity.generation): \(width)x\(height) stride=\(stride) bgra=\(isBGRA) flipY=\(flipY) nonBlack=\(stats.nonBlack)/\(stats.total) center=\(stats.centerRGBA)"
                )
            } else if isScheduledSample {
                LaunchDiagnostics.log(
                    "Metal frame #\(frameIndex) gen=\(surface.identity.generation): \(width)x\(height) stride=\(stride) bgra=\(isBGRA) flipY=\(flipY) nonBlack=\(stats.nonBlack)/\(stats.total) center=\(stats.centerRGBA)"
                )
            }
        }
        return .ready
    }

    private static func sampleFramePixels(
        pixels: UnsafePointer<UInt8>,
        width: Int,
        height: Int,
        strideBytes: Int,
        totalBytes: Int
    ) -> (nonBlack: Int, total: Int, centerRGBA: String) {
        let cols = min(32, max(1, width))
        let rows = min(18, max(1, height))
        var nonBlack = 0
        var total = 0
        for r in 0..<rows {
            let y = (r * height) / rows
            let rowOff = y * strideBytes
            for c in 0..<cols {
                let x = (c * width) / cols
                let off = rowOff + x * 4
                if off + 3 < totalBytes {
                    total += 1
                    let b0 = pixels[off]
                    let b1 = pixels[off + 1]
                    let b2 = pixels[off + 2]
                    if b0 != 0 || b1 != 0 || b2 != 0 {
                        nonBlack += 1
                    }
                }
            }
        }
        let cy = height / 2
        let cx = width / 2
        let coff = cy * strideBytes + cx * 4
        let centerRGBA: String
        if coff + 3 < totalBytes {
            centerRGBA = "(\(pixels[coff]),\(pixels[coff + 1]),\(pixels[coff + 2]),\(pixels[coff + 3]))"
        } else {
            centerRGBA = "oob"
        }
        return (nonBlack, total, centerRGBA)
    }

    func sendPointerMove(framePixel: CGPoint) {
        sendInputEvent { ev in
            ev.kind = UInt32(ShinkiEmuINPUT_POINTER_MOVE)
            ev.x = Double(framePixel.x)
            ev.y = Double(framePixel.y)
        }
    }

    func sendPointerButton(framePixel: CGPoint, secondary: Bool, pressed: Bool) {
        sendInputEvent { ev in
            ev.kind = UInt32(ShinkiEmuINPUT_POINTER_BUTTON)
            ev.pressed = pressed ? 1 : 0
            ev.button = UInt32(secondary ? ShinkiEmuBUTTON_SECONDARY : ShinkiEmuBUTTON_PRIMARY)
            ev.x = Double(framePixel.x)
            ev.y = Double(framePixel.y)
        }
    }

    func sendPointerCancel(secondary: Bool = false) {
        sendInputEvent { ev in
            ev.kind = UInt32(ShinkiEmuINPUT_POINTER_CANCEL)
            ev.button = UInt32(secondary ? ShinkiEmuBUTTON_SECONDARY : ShinkiEmuBUTTON_PRIMARY)
        }
    }

    func sendWheel(deltaLines: Double, framePixel: CGPoint) {
        sendInputEvent { ev in
            ev.kind = UInt32(ShinkiEmuINPUT_WHEEL)
            ev.x = 0
            ev.y = deltaLines
        }
    }

    func invokeMenuControl(_ control: UInt32) {
        stateLock.lock()
        let api = self.api
        let handle = self.sessionHandle
        let closing = self.isClosing
        stateLock.unlock()

        guard !closing, let api, let handle, let controlFn = api.pointee.control else { return }
        engineQueue.async { [weak self] in
            guard let self else { return }
            self.apiCallLock.lock()
            defer { self.apiCallLock.unlock() }
            self.stateLock.lock()
            let stillOpen = !self.isClosing && self.sessionHandle != nil
            self.stateLock.unlock()
            guard stillOpen else { return }
            var err = ShinkiEmuError()
            let ctrlStatus = controlFn(handle, control, &err)
            if ctrlStatus != ShinkiEmuOK {
                LaunchDiagnostics.log("control(\(control)) FAILED status=\(ctrlStatus) msg=\(formatShinkiError(err, status: ctrlStatus))")
            }
        }
    }

    func updateDrawableSize(_ size: CGSize, scaleFactor: CGFloat) {
        let w = UInt32(max(1, Int(size.width)))
        let h = UInt32(max(1, Int(size.height)))
        let s = max(1.0, Double(scaleFactor))

        stateLock.lock()
        currentWindowState.drawable_width = w
        currentWindowState.drawable_height = h
        currentWindowState.scale_factor = s
        let winState = currentWindowState
        let box = self.callbackBox
        stateLock.unlock()
        box?.updateViewport(width: w, height: h)

        sendInputEvent { ev in
            ev.kind = UInt32(ShinkiEmuINPUT_WINDOW)
            ev.window = winState
        }
    }

    func setPaused(_ paused: Bool) {
        stateLock.lock()
        currentWindowState.focused = paused ? 0 : 1
        currentWindowState.suspended = paused ? 1 : 0
        let api = self.api
        let handle = self.sessionHandle
        let closing = self.isClosing
        stateLock.unlock()

        guard !closing, let api, let handle, let controlFn = api.pointee.control else { return }
        engineQueue.async { [weak self] in
            guard let self else { return }
            self.apiCallLock.lock()
            defer { self.apiCallLock.unlock() }
            self.stateLock.lock()
            let stillOpen = !self.isClosing && self.sessionHandle != nil
            self.stateLock.unlock()
            guard stillOpen else { return }
            var err = ShinkiEmuError()
            let cmd = UInt32(paused ? ShinkiEmuCONTROL_PAUSE : ShinkiEmuCONTROL_RESUME)
            let ctrlStatus = controlFn(handle, cmd, &err)
            if ctrlStatus != ShinkiEmuOK {
                LaunchDiagnostics.log("control(pause=\(paused)) FAILED status=\(ctrlStatus) msg=\(formatShinkiError(err, status: ctrlStatus))")
            }
        }
        DispatchQueue.main.async {
            if case .running = self.phase, paused {
                self.phase = .paused
            } else if case .paused = self.phase, !paused {
                self.phase = .running
            }
        }
    }

    func answerModal(buttonId: UInt32) {
        stateLock.lock()
        let box = self.callbackBox
        stateLock.unlock()
        box?.resolveModal(buttonId: buttonId)
    }

    func stop(onClosed: (() -> Void)? = nil) {
        stateLock.lock()
        if isClosing {
            stateLock.unlock()
            if let onClosed {
                DispatchQueue.main.async { onClosed() }
            }
            return
        }
        isClosing = true
        let api = self.api
        let handle = self.sessionHandle
        let box = self.callbackBox
        let rawPtr = self.retainedBoxPtr
        self.sessionHandle = nil
        self.api = nil
        self.retainedBoxPtr = nil
        stateLock.unlock()

        box?.markCancelled()

        let callLock = self.apiCallLock
        LaunchDiagnostics.log("stop() requested hasSession=\(handle != nil)")
        engineQueue.async { [weak self] in
            if let api, let handle {
                api.pointee.cancel?(handle)
                callLock.lock()
                var err = ShinkiEmuError()
                let closeStatus = api.pointee.close?(handle, &err) ?? ShinkiEmuOK
                callLock.unlock()
                if closeStatus == ShinkiEmuOK {
                    LaunchDiagnostics.log("close() OK")
                } else {
                    let closeMsg = formatShinkiError(err, status: closeStatus)
                    LaunchDiagnostics.log("close() FAILED status=\(closeStatus) msg=\(closeMsg)")
                }
            }
            // [DSH-PATCH-25b 20261208] 每次 stop 都卸载常驻 core（无论有没有 session、close 成功与否）。
            // 实测「退出 → 再进」：上一局的 TJS 对象（menus.tjs / mainwindow.tjs 的 finalize）会在
            // 新一局启动时访问已释放的全局 → "Accessing to nullptr object" → startup.tjs 抛错
            // → open() 返回 KRKR_NATIVE_EXCEPTION(status=7)；随后 framework 内 runtime_poisoned 被置位，
            // 再开就是 status=3。只卸载 close 失败的 core 不够（本例 close 是 OK 的），
            // 且 open 直接失败时没有 session 可 close —— 所以放在 if 之外，无条件执行。
            // 代价约百毫秒，换来每局都是干净 dlopen。
            // [DSH-PATCH-25d 20261209] experiment switch: LILAS_NO_EVICT=1 keeps the resident core
            // mapped so the next session reuses the still-initialized engine (no re-init at all).
            let dshNoEvict = ProcessInfo.processInfo.environment["LILAS_NO_EVICT"] == "1"
            if dshNoEvict {
                LaunchDiagnostics.log("[DSH-PATCH-25d] keep resident core (LILAS_NO_EVICT=1)")
            } else {
                ShinkiCoreLoader.evictAll()
            }
            if let rawPtr {
                Unmanaged<SessionCallbackBox>.fromOpaque(rawPtr).release()
            }
            DispatchQueue.main.async {
                onClosed?()
                self?.activeModal = nil
                self?.coreMenuItems = []
                self?.phase = .finished
            }
        }
    }

    // MARK: - Schema-Validated Config Builder

    private func buildMatchedConfigPairs(
        schema: [DeclaredConfigField],
        encoding: TextEncodingOption,
        customFontPath: String?
    ) -> [(id: String, kind: UInt32, value: String)] {
        guard !schema.isEmpty else { return [] }
        var pairs: [(String, UInt32, String)] = []

        let encodingCandidates: [String] = {
            switch encoding {
            case .gbk: return ["gbk", "cp936", "zh_cn", "zh-cn", "zh"]
            case .sjis: return ["sjis", "shift-jis", "shift_jis", "cp932", "ja", "jp"]
            case .big5: return ["big5", "cp950", "zh_tw", "zh-tw"]
            case .utf8: return ["utf8", "utf-8"]
            case .auto: return ["auto"]
            }
        }()

        for field in schema {
            let lowerId = field.id.lowercased()
            if (lowerId.contains("nls") || lowerId.contains("encoding") || lowerId.contains("charset") || lowerId.contains("codepage")),
               field.valueKind == UInt32(ShinkiEmuVALUE_ENUM) {
                if let matchedChoice = field.choices.first(where: { choice in
                    encodingCandidates.contains(choice.lowercased())
                }) {
                    pairs.append((field.id, UInt32(ShinkiEmuVALUE_ENUM), matchedChoice))
                }
            } else if let fontPath = customFontPath,
                      !fontPath.isEmpty,
                      lowerId.contains("font"),
                      field.valueKind == UInt32(ShinkiEmuVALUE_STRING),
                      (field.flags & UInt32(ShinkiEmuCONFIG_FLAG_FILE_PATH)) != 0 {
                pairs.append((field.id, UInt32(ShinkiEmuVALUE_STRING), fontPath))
            }
        }
        return pairs
    }

    private func withConfigEntries<R>(
        _ pairs: [(id: String, kind: UInt32, value: String)],
        body: (UnsafePointer<ShinkiEmuConfigEntry>?, Int) -> R
    ) -> R {
        if pairs.isEmpty {
            return body(nil, 0)
        }
        var buffers: [UnsafeMutableBufferPointer<UInt8>] = []
        defer {
            for buf in buffers {
                buf.deallocate()
            }
        }
        func allocBytes(_ s: String) -> ShinkiEmuBytes {
            let arr = Array(s.utf8)
            if arr.isEmpty { return ShinkiEmuBytes(data: nil, len: 0) }
            let buf = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: arr.count)
            _ = buf.initialize(from: arr)
            buffers.append(buf)
            return ShinkiEmuBytes(data: UnsafePointer(buf.baseAddress), len: arr.count)
        }

        var entries: [ShinkiEmuConfigEntry] = pairs.map { pair in
            var entry = ShinkiEmuConfigEntry()
            entry.id = allocBytes(pair.id)
            entry.value.kind = pair.kind
            entry.value.text = allocBytes(pair.value)
            return entry
        }
        return entries.withUnsafeBufferPointer { buf in
            body(buf.baseAddress, buf.count)
        }
    }

    private func releaseRetainedBoxIfUnopened() {
        stateLock.lock()
        let rawPtr = self.retainedBoxPtr
        self.retainedBoxPtr = nil
        self.callbackBox = nil
        stateLock.unlock()
        if let rawPtr {
            Unmanaged<SessionCallbackBox>.fromOpaque(rawPtr).release()
        }
    }

    private func sendInputEvent(_ configure: @escaping (inout ShinkiEmuInputEvent) -> Void) {
        engineQueue.async { [weak self] in
            guard let self else { return }
            self.apiCallLock.lock()
            defer { self.apiCallLock.unlock() }
            self.stateLock.lock()
            guard !self.isClosing, let api = self.api, let handle = self.sessionHandle else {
                self.stateLock.unlock()
                return
            }
            let displayed = self.lastFrameIdentity
            let winState = self.currentWindowState
            self.stateLock.unlock()

            guard let inputFn = api.pointee.input else { return }
            var ev = ShinkiEmuInputEvent()
            ev.displayed = displayed
            ev.window = winState
            configure(&ev)
            var err = ShinkiEmuError()
            let status = inputFn(handle, &ev, 1, &err)
            if status != ShinkiEmuOK {
                var shouldLog = false
                self.stateLock.lock()
                if self.inputErrorLogCount < 8 {
                    self.inputErrorLogCount += 1
                    shouldLog = true
                }
                self.stateLock.unlock()
                if shouldLog {
                    LaunchDiagnostics.log("input() FAILED kind=\(ev.kind) status=\(status) msg=\(formatShinkiError(err, status: status))")
                }
            }
        }
    }

    deinit {
        stop()
    }
}


extension ShinkiEngineSession {
    /// [DSH-ENGINE-SELFTEST] dlopen every bundled engine framework and verify the ABI entry point.
    /// Used by the simulator hook `LILAS_SIM_ENGINE_SELFTEST=1` to prove packaging/signing is sane.
    static func runBundledEngineSelfTest() {
        for descriptor in EngineRegistry.allDescriptors {
            guard let url = descriptor.binaryURL else {
                LaunchDiagnostics.log("[DSH-SELFTEST] \(descriptor.engineId) framework-missing")
                continue
            }
            if let handle = dlopen(url.path, RTLD_NOW | RTLD_LOCAL) {
                let hasABI = dlsym(handle, "shinki_emu_query") != nil
                LaunchDiagnostics.log("[DSH-SELFTEST] \(descriptor.engineId) dlopen=ok abi=\(hasABI) path=\(url.lastPathComponent)")
                dlclose(handle)
            } else {
                let reason = dlerror().map { String(cString: $0) } ?? "unknown"
                LaunchDiagnostics.log("[DSH-SELFTEST] \(descriptor.engineId) dlopen=FAILED \(reason)")
            }
        }
    }
}
