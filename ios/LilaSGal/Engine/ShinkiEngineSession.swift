import Darwin
import Foundation
import os
import SwiftUI

// MARK: - Modal Dialog Model (Engine -> Native SwiftUI Alert)

struct EngineModalButton: Identifiable {
    let id: UInt32
    let label: String
}

struct EngineModalPrompt: Identifiable {
    let id: UInt64
    let title: String
    let message: String
    let buttons: [EngineModalButton]
}

// MARK: - Loaded Dynamic Framework Cache (Process-Resident)

private final class LoadedShinkiCore {
    let frameworkName: String
    let dlHandle: UnsafeMutableRawPointer
    let api: UnsafePointer<ShinkiEmuCoreApi>
    var initialized: Bool = false

    init(frameworkName: String, dlHandle: UnsafeMutableRawPointer, api: UnsafePointer<ShinkiEmuCoreApi>) {
        self.frameworkName = frameworkName
        self.dlHandle = dlHandle
        self.api = api
    }
}

private enum ShinkiCoreLoader {
    private static let lock = NSLock()
    private static var loaded: [String: LoadedShinkiCore] = [:]
    private static let logger = Logger(subsystem: "com.lilasgal.app", category: "ShinkiCore")

    private static let diagEmit: @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<ShinkiEmuLogRecord>?) -> Void = { _, recordPtr in
        guard let record = recordPtr?.pointee else { return }
        let msg = ShinkiCoreLoader.decodeBytes(record.message)
        if msg.isEmpty { return }
        switch record.level {
        case UInt32(ShinkiEmuLOG_ERROR):
            ShinkiCoreLoader.logger.error("\(msg, privacy: .public)")
        case UInt32(ShinkiEmuLOG_WARN):
            ShinkiCoreLoader.logger.warning("\(msg, privacy: .public)")
        default:
            ShinkiCoreLoader.logger.info("\(msg, privacy: .public)")
        }
    }

    private static let diagFlush: @convention(c) (UnsafeMutableRawPointer?) -> Void = { _ in }

    static func decodeBytes(_ b: ShinkiEmuBytes) -> String {
        guard let ptr = b.data, b.len > 0 else { return "" }
        let buf = UnsafeBufferPointer(start: ptr, count: b.len)
        return String(decoding: buf, as: UTF8.self)
    }

    static func load(frameworkName: String, binaryURL: URL) throws -> UnsafePointer<ShinkiEmuCoreApi> {
        lock.lock()
        defer { lock.unlock() }

        if let existing = loaded[frameworkName] {
            return existing.api
        }

        guard let handle = dlopen(binaryURL.path, RTLD_NOW | RTLD_LOCAL) else {
            let reason = dlerror().map { String(cString: $0) } ?? "unknown dlopen failure"
            throw NSError(
                domain: "LilaSGal.Engine",
                code: -100,
                userInfo: [NSLocalizedDescriptionKey: "无法加载引擎框架 \(frameworkName).framework：\(reason)"]
            )
        }

        guard let sym = dlsym(handle, "shinki_emu_query") else {
            let reason = dlerror().map { String(cString: $0) } ?? "missing shinki_emu_query"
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
            throw NSError(
                domain: "LilaSGal.Engine",
                code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: "引擎 ABI v\(ShinkiEmuABI_VERSION) 协商失败（状态码 \(status)）"]
            )
        }

        let core = LoadedShinkiCore(frameworkName: frameworkName, dlHandle: handle, api: api)
        if let initFn = api.pointee.initialize {
            var diag = ShinkiEmuDiagnostics(
                header: ShinkiEmuHeader(
                    size: UInt32(MemoryLayout<ShinkiEmuDiagnostics>.size),
                    version: UInt32(ShinkiEmuABI_VERSION)
                ),
                context: nil,
                emit: diagEmit,
                flush: diagFlush
            )
            var err = ShinkiEmuError()
            let initStatus = initFn(&diag, &err)
            if initStatus != ShinkiEmuOK && initStatus != ShinkiEmuINVALID_STATE {
                throw NSError(
                    domain: "LilaSGal.Engine",
                    code: Int(initStatus),
                    userInfo: [NSLocalizedDescriptionKey: "引擎初始化失败：\(formatShinkiError(err, status: initStatus))"]
                )
            }
        }
        core.initialized = true
        loaded[frameworkName] = core
        return api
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

    var onTitleChanged: ((String) -> Void)?
    var onModalRequested: ((EngineModalPrompt) -> Void)?
    var onModalDismissed: (() -> Void)?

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
        switch Int32(req.kind) {
        case ShinkiEmuWINDOW_TITLE:
            let title = ShinkiCoreLoader.decodeBytes(req.text)
            if !title.isEmpty {
                onTitleChanged?(title)
            }
            return ShinkiEmuOK

        case ShinkiEmuWINDOW_QUERY_STATE:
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

    private static var nextEpochCounter: UInt64 = 1

    func start(
        frameworkName: String,
        binaryURL: URL,
        gameRootURL: URL,
        drawableSize: CGSize,
        scaleFactor: CGFloat
    ) {
        let initialWidth = UInt32(max(320, Int(drawableSize.width)))
        let initialHeight = UInt32(max(240, Int(drawableSize.height)))
        let scale = max(1.0, Double(scaleFactor))

        DispatchQueue.main.async {
            self.phase = .loading("正在启动 \(frameworkName) 引擎…")
        }

        let box = SessionCallbackBox()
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

        engineQueue.async { [weak self] in
            guard let self else { return }
            do {
                let loadedApi = try ShinkiCoreLoader.load(frameworkName: frameworkName, binaryURL: binaryURL)
                guard let openFn = loadedApi.pointee.open else {
                    throw NSError(domain: "LilaSGal.Engine", code: -102, userInfo: [NSLocalizedDescriptionKey: "引擎未实现 open 接口"])
                }

                let pathUTF8 = Array(gameRootURL.path.utf8)
                var openResult = ShinkiEmuOpenResult()
                var err = ShinkiEmuError()

                let status: ShinkiEmuStatus = pathUTF8.withUnsafeBufferPointer { pathBuf in
                    var req = ShinkiEmuOpenRequest()
                    req.header = ShinkiEmuHeader(
                        size: UInt32(MemoryLayout<ShinkiEmuOpenRequest>.size),
                        version: UInt32(ShinkiEmuABI_VERSION)
                    )
                    req.game_path = ShinkiEmuBytes(data: pathBuf.baseAddress, len: pathBuf.count)
                    req.session_epoch = epoch
                    req.configuration = nil
                    req.configuration_count = 0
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
                    req.module_owner = nil
                    req.render_extent = ShinkiEmuExtent(width: 0, height: 0)
                    return openFn(&req, &openResult, &err)
                }

                if status != ShinkiEmuOK || openResult.session == nil {
                    let msg = formatShinkiError(err, status: status)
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
                DispatchQueue.main.async {
                    self.rasterSize = initialRaster
                    self.phase = .running
                }
            } catch {
                self.releaseRetainedBoxIfUnopened()
                DispatchQueue.main.async {
                    self.phase = .failed(error.localizedDescription)
                }
            }
        }
    }

    /// Called on every MTKView frame (60Hz) to pull the latest immutable CPU frame lease
    /// and upload it into the Metal GPU texture, releasing the lease immediately afterward.
    func pollAndUploadFrame(into renderer: MetalFrameRenderer) {
        guard apiCallLock.try() else { return }
        defer { apiCallLock.unlock() }

        stateLock.lock()
        guard !isClosing, let api = self.api, let handle = self.sessionHandle else {
            stateLock.unlock()
            return
        }
        let knownIdentity = self.lastFrameIdentity
        stateLock.unlock()

        guard let frameFn = api.pointee.frame else { return }
        var surface = ShinkiEmuFrameSurface()
        var err = ShinkiEmuError()
        let status = frameFn(handle, knownIdentity, &surface, &err)

        guard status == ShinkiEmuOK else { return }
        guard surface.state == UInt32(ShinkiEmuFRAME_READY),
              let pixelPtr = surface.cpu.pixels.data,
              surface.info.raster.width > 0,
              surface.info.raster.height > 0 else {
            return
        }

        defer {
            if let releaseFn = surface.cpu.release {
                releaseFn(surface.cpu.owner)
            }
        }

        let width = Int(surface.info.raster.width)
        let height = Int(surface.info.raster.height)
        let stride = max(Int(surface.info.stride), width * 4)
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

        stateLock.lock()
        self.lastFrameIdentity = surface.identity
        stateLock.unlock()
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

    func updateDrawableSize(_ size: CGSize, scaleFactor: CGFloat) {
        let w = UInt32(max(1, Int(size.width)))
        let h = UInt32(max(1, Int(size.height)))
        let s = max(1.0, Double(scaleFactor))

        stateLock.lock()
        currentWindowState.drawable_width = w
        currentWindowState.drawable_height = h
        currentWindowState.scale_factor = s
        let winState = currentWindowState
        stateLock.unlock()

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
            _ = controlFn(handle, UInt32(paused ? ShinkiEmuCONTROL_PAUSE : ShinkiEmuCONTROL_RESUME), &err)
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

    func stop() {
        stateLock.lock()
        if isClosing {
            stateLock.unlock()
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
        engineQueue.async { [weak self] in
            if let api, let handle {
                api.pointee.cancel?(handle)
                callLock.lock()
                var err = ShinkiEmuError()
                _ = api.pointee.close?(handle, &err)
                callLock.unlock()
            }
            if let rawPtr {
                Unmanaged<SessionCallbackBox>.fromOpaque(rawPtr).release()
            }
            DispatchQueue.main.async {
                self?.activeModal = nil
                self?.phase = .finished
            }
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
            _ = inputFn(handle, &ev, 1, &err)
        }
    }

    deinit {
        stop()
    }
}
