import SwiftUI
import UIKit

struct PlayerContainerView: View {
    let game: GameItem
    @ObservedObject var store: GameLibraryStore
    private let adoptedSession: ShinkiEngineSession?

    init(game: GameItem, store: GameLibraryStore, adoptedSession: ShinkiEngineSession? = nil) {
        self.game = game
        self._store = ObservedObject(wrappedValue: store)
        self.adoptedSession = adoptedSession
        self._shinkiSession = StateObject(wrappedValue: adoptedSession ?? ShinkiEngineSession())
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var exiting = false
    @StateObject private var shinkiSession: ShinkiEngineSession
    @StateObject private var gamepad = GamepadInputBridge()
    @State private var metalRenderer: MetalFrameRenderer?
    @State private var showInGameMenu = false
    @State private var showQuickMenu = false
    @State private var showDiagnosticsLog = false
    @AppStorage("lilas.player.aspectFill") private var aspectFillMode = false
    @AppStorage("lilas.player.orientation") private var orientationPrefRaw: String = PlayerOrientationPreference.landscape.rawValue
    @AppStorage("lilas.player.keepScreenAwake") private var keepScreenAwake = true
    @AppStorage("lilas.ball.quickSaveLoad") private var ballShowQuickSaveLoad = false
    @AppStorage("lilas.ball.autoSkip") private var ballShowAutoSkip = false
    @AppStorage(LaunchDiagnostics.preference) private var debugEnabled = false
    @State private var sessionStartDate = Date()
    @State private var resolvedRootURL: URL?
    @State private var stopScopeHandler: (() -> Void)?
    @State private var lastGestureHint: String = "三指轻点呼出菜单"
    @State private var hasStartedEngine = false

    #if targetEnvironment(simulator)
    @State private var hasScheduledSimScript = false
    @State private var keptAliveOnceTested = false
    @State private var simReopenRemaining: Int = Int(ProcessInfo.processInfo.environment["LILAS_SIM_REOPEN_LOOP"] ?? "") ?? 0
    #endif

    private var orientationPreference: PlayerOrientationPreference {
        PlayerOrientationPreference(rawValue: orientationPrefRaw) ?? .landscape
    }

    private var bundledDescriptor: BundledEngineDescriptor? {
        EngineRegistry.descriptor(for: game.engineId)
    }

    private var usesLiveShinkiCore: Bool {
        game.renderMode != .webview && (bundledDescriptor?.isInstalled == true)
    }

    private var shouldCaptureGameTouches: Bool {
        guard game.renderMode != .webview,
              !showInGameMenu,
              !showQuickMenu,
              !showDiagnosticsLog,
              shinkiSession.activeModal == nil else {
            return false
        }
        return usesLiveShinkiCore ? (shinkiSession.phase == .running) : true
    }

    private var floatingQuickActions: [FloatingQuickAction] {
        var actions: [FloatingQuickAction] = [
            FloatingQuickAction(
                id: "rightClick",
                title: "右键",
                systemImage: "cursorarrow.click.2"
            ) {
                triggerSyntheticRightClick()
            },
            FloatingQuickAction(
                id: "aspectFill",
                title: aspectFillMode ? "适应" : "铺满",
                systemImage: aspectFillMode
                    ? "arrow.down.right.and.arrow.up.left"
                    : "arrow.up.left.and.arrow.down.right"
            ) {
                aspectFillMode.toggle()
            },
        ]
        if ballShowQuickSaveLoad {
            actions.append(
                FloatingQuickAction(
                    id: "quickSave",
                    title: "快存",
                    systemImage: "bolt.badge.a"
                ) {
                    triggerQuickSave()
                }
            )
            actions.append(
                FloatingQuickAction(
                    id: "quickLoad",
                    title: "快读",
                    systemImage: "arrow.counterclockwise.circle"
                ) {
                    triggerQuickLoad()
                }
            )
        }
        if ballShowAutoSkip {
            actions.append(
                FloatingQuickAction(
                    id: "autoRead",
                    title: "自动",
                    systemImage: "play.circle"
                ) {
                    triggerAutoRead()
                }
            )
            actions.append(
                FloatingQuickAction(
                    id: "fastSkip",
                    title: "快进",
                    systemImage: "forward.fill"
                ) {
                    triggerSkipPulse()
                }
            )
        }
        if !ballShowQuickSaveLoad && !ballShowAutoSkip, let primaryCoreItem = shinkiSession.coreMenuItems.first {
            actions.append(
                FloatingQuickAction(
                    id: "core-\(primaryCoreItem.id)",
                    title: String(primaryCoreItem.label.prefix(4)),
                    systemImage: primaryCoreItem.systemImageName
                ) {
                    metalRenderer?.wakeHighRefreshRate()
                    shinkiSession.invokeMenuControl(primaryCoreItem.control)
                }
            )
        }
        actions.append(
            FloatingQuickAction(
                id: "fullMenu",
                title: "菜单",
                systemImage: "slider.horizontal.3"
            ) {
                showInGameMenu = true
            }
        )
        actions.append(
            FloatingQuickAction(
                id: "exit",
                title: "退出",
                systemImage: "rectangle.portrait.and.arrow.right",
                isDestructive: true
            ) {
                requestExit()
            }
        )
        return actions
    }

    private var gameCanvas: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let rootURL = resolvedRootURL {
                playerSurface(rootURL: rootURL)
                    .overlay {
                        if game.renderMode != .webview {
                            MinimalGestureCaptureView(
                                isInputEnabled: shouldCaptureGameTouches,
                                onPrimaryDown: { pt, viewSize in
                                    metalRenderer?.wakeHighRefreshRate()
                                    lastGestureHint = "左键按下 (\(Int(pt.x)), \(Int(pt.y)))"
                                    if let fp = mappedPixel(pt, in: viewSize) {
                                        shinkiSession.sendPointerMove(framePixel: fp)
                                        shinkiSession.sendPointerButton(framePixel: fp, secondary: false, pressed: true)
                                    }
                                },
                                onPrimaryMove: { pt, viewSize in
                                    metalRenderer?.wakeHighRefreshRate()
                                    if let fp = mappedPixel(pt, in: viewSize) {
                                        shinkiSession.sendPointerMove(framePixel: fp)
                                    }
                                },
                                onPrimaryUp: { pt, viewSize in
                                    metalRenderer?.wakeHighRefreshRate()
                                    lastGestureHint = "左键推进 (\(Int(pt.x)), \(Int(pt.y)))"
                                    if let fp = mappedPixel(pt, in: viewSize) {
                                        shinkiSession.sendPointerMove(framePixel: fp)
                                        shinkiSession.sendPointerButton(framePixel: fp, secondary: false, pressed: false)
                                    }
                                },
                                onPrimaryCancel: {
                                    shinkiSession.sendPointerCancel(secondary: false)
                                },
                                onSecondaryTap: { pt, viewSize in
                                    metalRenderer?.wakeHighRefreshRate()
                                    LilaSHaptics.light()
                                    lastGestureHint = "右键菜单"
                                    if let fp = mappedPixel(pt, in: viewSize) {
                                        shinkiSession.sendPointerMove(framePixel: fp)
                                        shinkiSession.sendPointerButton(framePixel: fp, secondary: true, pressed: true)
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.045) {
                                            shinkiSession.sendPointerButton(framePixel: fp, secondary: true, pressed: false)
                                        }
                                    }
                                },
                                onWheelDelta: { dy, pt, viewSize in
                                    metalRenderer?.wakeHighRefreshRate()
                                    lastGestureHint = dy > 0 ? "滚轮向上（历史记录）" : "滚轮向下"
                                    let fp = mappedPixel(pt, in: viewSize) ?? .zero
                                    shinkiSession.sendWheel(deltaLines: dy > 0 ? 1.0 : -1.0, framePixel: fp)
                                },
                                onOpenMenu: {
                                    LilaSHaptics.light()
                                    showQuickMenu = false
                                    showInGameMenu = true
                                }
                            )
                            .ignoresSafeArea()
                        }
                    }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "folder.badge.questionmark")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("无法访问游戏目录")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text("如果是「原地直玩」目录，请返回游戏库重新授权文件夹。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("返回游戏库") { requestExit() }
                        .buttonStyle(.borderedProminent)
                }
                .padding()
            }

            if usesLiveShinkiCore {
                liveEngineOverlay
                    .zIndex(50)
            }
        }
        .overlay {
            FloatingMenuButton(
                quickActions: floatingQuickActions,
                onOpenFullMenu: {
                    LaunchDiagnostics.log("[UI] In-game full menu opened via long press")
                    showInGameMenu = true
                },
                isQuickMenuOpen: $showQuickMenu
            )
        }
    }

    var body: some View {
        gameCanvas
            .statusBarHidden(true)
            .persistentSystemOverlays(.hidden)
            .onAppear {
                UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
                sessionStartDate = Date()
                store.markPlayed(game)
                if let resolved = store.resolveGameURL(for: game) {
                    resolvedRootURL = resolved.url
                    stopScopeHandler = resolved.stopScope
                    if game.engineId == "krkr" {
                        cleanStaleLilaSStartupStubIfNeeded(at: resolved.url)
                    }
                }
                adoptKeptSessionIfAvailable()
                configureGamepad()
                #if targetEnvironment(simulator)
                if ProcessInfo.processInfo.environment["LILAS_SIM_OPEN_QUICK_MENU"] == "1" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                        showQuickMenu = true
                    }
                }
                #endif
            }
            .onDisappear {
                gamepad.stop()
                UIApplication.shared.isIdleTimerDisabled = false
                let elapsed = Int(Date().timeIntervalSince(sessionStartDate))
                store.recordPlayDuration(elapsed, for: game)
                if !exiting && keepSessionForLater() {
                    return
                }
                let releaseScope = stopScopeHandler
                stopScopeHandler = nil
                shinkiSession.stop {
                    releaseScope?()
                }
            }
            .onChange(of: keepScreenAwake) { _, awake in
                UIApplication.shared.isIdleTimerDisabled = awake
            }
            .onChange(of: orientationPrefRaw) { _, _ in
                guard !exiting else { return }
                AppOrientationController.applyPlayerOrientation(orientationPreference)
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard !exiting, usesLiveShinkiCore else { return }
                switch newPhase {
                case .active:
                    shinkiSession.setPaused(false)
                case .inactive, .background:
                    shinkiSession.setPaused(true)
                @unknown default:
                    break
                }
            }
            .onChange(of: showInGameMenu) { _, showing in
                if !exiting && usesLiveShinkiCore {
                    shinkiSession.setPaused(showing)
                }
            }
            #if targetEnvironment(simulator)
            .onChange(of: shinkiSession.phase) { _, newPhase in
                if newPhase == .running && !hasScheduledSimScript {
                    hasScheduledSimScript = true
                    runSimulatorAutoScriptIfConfigured()
                }
                if newPhase == .running,
                   ProcessInfo.processInfo.environment["LILAS_SIM_KEEPALIVE_TEST"] == "1",
                   !keptAliveOnceTested {
                    keptAliveOnceTested = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                        LaunchDiagnostics.log("[DSH-KEEPALIVE-TEST] keep()")
                        _ = keepSessionForLater()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                            LaunchDiagnostics.log("[DSH-KEEPALIVE-TEST] adopt()")
                            adoptKeptSessionIfAvailable()
                            LaunchDiagnostics.log("[DSH-KEEPALIVE-TEST] resumed phase=\(shinkiSession.phase)")
                        }
                    }
                }
                if newPhase == .running, simReopenRemaining > 0,
                   let root = resolvedRootURL, let bin = bundledDescriptor?.binaryURL {
                    let remaining = simReopenRemaining - 1
                    simReopenRemaining = remaining
                    DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                        LaunchDiagnostics.log("[DSH-SIM-LOOP] stop() remaining=\(remaining)")
                        shinkiSession.stop()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) {
                            LaunchDiagnostics.log("[DSH-SIM-LOOP] restart remaining=\(remaining)")
                            startEngine(binaryURL: bin, rootURL: root,
                                        size: CGSize(width: 2622, height: 1206), scale: 3.0)
                        }
                    }
                }
            }
            .onChange(of: shinkiSession.activeModal?.id) { _, _ in
                handleTestPrompt()
            }
            #endif
            .onChange(of: shinkiSession.phase) { _, newPhase in
                guard newPhase == .finished else { return }
                #if targetEnvironment(simulator)
                if ProcessInfo.processInfo.environment["LILAS_SIM_REOPEN_LOOP"] != nil { return }
                #endif
                LaunchDiagnostics.log("[UI] session finished, returning to library")
                requestExit()
            }
            .alert(
                shinkiSession.activeModal?.title ?? "游戏提示",
                isPresented: Binding(
                    get: { shinkiSession.activeModal != nil },
                    set: { _ in }
                )
            ) {
                if let modal = shinkiSession.activeModal {
                    ForEach(modal.buttons) { btn in
                        Button(btn.label) {
                            shinkiSession.answerModal(buttonId: btn.id)
                        }
                    }
                }
            } message: {
                if let modal = shinkiSession.activeModal {
                    Text(modal.message)
                }
            }
            .sheet(isPresented: $showInGameMenu, onDismiss: sheetClosed) {
                inGameControlSheet
            }
            .sheet(isPresented: $showDiagnosticsLog, onDismiss: sheetClosed) {
                LaunchDiagnosticsSheet()
            }
    }

    private func triggerSyntheticRightClick() {
        metalRenderer?.wakeHighRefreshRate()
        let src = currentFrameSize()
        let center = CGPoint(x: src.width * 0.5, y: src.height * 0.5)
        shinkiSession.sendPointerMove(framePixel: center)
        shinkiSession.sendPointerButton(framePixel: center, secondary: true, pressed: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            shinkiSession.sendPointerButton(framePixel: center, secondary: true, pressed: false)
        }
    }

    private func triggerSyntheticAdvance() {
        metalRenderer?.wakeHighRefreshRate()
        let src = currentFrameSize()
        let center = CGPoint(x: src.width * 0.5, y: src.height * 0.5)
        shinkiSession.sendPointerMove(framePixel: center)
        shinkiSession.sendPointerButton(framePixel: center, secondary: false, pressed: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.045) {
            shinkiSession.sendPointerButton(framePixel: center, secondary: false, pressed: false)
        }
    }

    private func triggerKeyTap(_ physicalKey: String, holdSeconds: Double = 0.06) {
        metalRenderer?.wakeHighRefreshRate()
        shinkiSession.sendKey(physicalKey: physicalKey, pressed: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + holdSeconds) {
            shinkiSession.sendKey(physicalKey: physicalKey, pressed: false)
        }
    }

    private func triggerQuickSave() {
        if let item = shinkiSession.coreMenuItems.first(where: { Int32($0.icon) == ShinkiEmuMENU_ICON_QUICK_SAVE }) {
            metalRenderer?.wakeHighRefreshRate()
            shinkiSession.invokeMenuControl(item.control)
        } else {
            triggerKeyTap("F2")
        }
    }

    private func triggerQuickLoad() {
        if let item = shinkiSession.coreMenuItems.first(where: { Int32($0.icon) == ShinkiEmuMENU_ICON_QUICK_LOAD }) {
            metalRenderer?.wakeHighRefreshRate()
            shinkiSession.invokeMenuControl(item.control)
        } else {
            triggerKeyTap("F3")
        }
    }

    private func triggerAutoRead() {
        if let item = shinkiSession.coreMenuItems.first(where: { Int32($0.icon) == ShinkiEmuMENU_ICON_AUTO }) {
            metalRenderer?.wakeHighRefreshRate()
            shinkiSession.invokeMenuControl(item.control)
        } else {
            triggerKeyTap("KeyA")
        }
    }

    private func triggerSkipPulse() {
        if let item = shinkiSession.coreMenuItems.first(where: { Int32($0.icon) == ShinkiEmuMENU_ICON_SKIP }) {
            metalRenderer?.wakeHighRefreshRate()
            shinkiSession.invokeMenuControl(item.control)
        } else {
            triggerKeyTap("ControlLeft", holdSeconds: 0.35)
        }
    }

    private func currentFrameSize() -> CGSize {
        if let src = metalRenderer?.sourceSize, src.width > 0, src.height > 0 {
            return src
        }
        return shinkiSession.rasterSize.width > 0 ? shinkiSession.rasterSize : CGSize(width: 1280, height: 720)
    }

    private func configureGamepad() {
        gamepad.onAdvance = {
            guard !showInGameMenu && !showDiagnosticsLog else { return }
            triggerSyntheticAdvance()
        }
        gamepad.onSecondaryClick = {
            guard !showInGameMenu && !showDiagnosticsLog else { return }
            triggerSyntheticRightClick()
        }
        gamepad.onQuickSave = {
            guard !showInGameMenu && !showDiagnosticsLog else { return }
            LilaSHaptics.light()
            triggerQuickSave()
        }
        gamepad.onWheel = { delta in
            guard !showInGameMenu && !showDiagnosticsLog else { return }
            metalRenderer?.wakeHighRefreshRate()
            let src = currentFrameSize()
            shinkiSession.sendWheel(deltaLines: delta, framePixel: CGPoint(x: src.width * 0.5, y: src.height * 0.5))
        }
        gamepad.onKey = { key, pressed in
            guard !showInGameMenu && !showDiagnosticsLog else { return }
            metalRenderer?.wakeHighRefreshRate()
            shinkiSession.sendKey(physicalKey: key, pressed: pressed)
        }
        gamepad.onToggleMenu = {
            LilaSHaptics.light()
            showQuickMenu = false
            showInGameMenu.toggle()
        }
        gamepad.start()
    }

    private func requestExit() {
        guard !exiting else { return }
        LaunchDiagnostics.log("[UI] player exit requested")
        exiting = true
        showQuickMenu = false
        if showInGameMenu || showDiagnosticsLog {
            showInGameMenu = false
            showDiagnosticsLog = false
        } else {
            dismiss()
        }
    }

    private func sheetClosed() {
        if exiting {
            LaunchDiagnostics.log("[UI] dismiss player after sheet")
            dismiss()
        }
    }

    @ViewBuilder
    private var liveEngineOverlay: some View {
        switch shinkiSession.phase {
        case .idle:
            loadingEngineCard(message: "正在启动游戏引擎…")
        case .loading(let msg):
            loadingEngineCard(message: msg.isEmpty ? "正在启动游戏引擎…" : msg)
        case .failed(let reason):
            VStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.orange)
                Text("引擎启动遇到问题")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(reason)
                    .font(.caption.monospaced())
                    .foregroundStyle(.white.opacity(0.82))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
                HStack(spacing: 12) {
                    if debugEnabled {
                        Button("查看日志") { showDiagnosticsLog = true }.buttonStyle(.bordered)
                    }
                    Button("返回游戏库") { requestExit() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(24)
            .lilasGlassCard(cornerRadius: 26)
            .padding(.horizontal, 24)
        case .finished:
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.environment["LILAS_SIM_REOPEN_LOOP"] != nil {
                VStack(spacing: 14) {
                    Text("游戏已结束")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Button("返回游戏库") { requestExit() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(24)
                .lilasGlassCard(cornerRadius: 24)
            } else {
                EmptyView()
            }
            #else
            EmptyView()
            #endif
        case .running, .paused:
            EmptyView()
        }
    }

    #if targetEnvironment(simulator)
    private func handleTestPrompt() {
        guard ProcessInfo.processInfo.environment["LILAS_SIM_AUTO_MODAL"] == "1",
              let modal = shinkiSession.activeModal, modal.buttons.count == 1,
              let first = modal.buttons.first, modal.isInformational else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard shinkiSession.activeModal?.id == modal.id else { return }
            shinkiSession.answerModal(buttonId: first.id)
        }
    }
    #endif

    private func loadingEngineCard(message: String) -> some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
                .tint(LilaSTheme.lilacBright)
            Text(message)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
            Text(game.title)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.76))
                .lineLimit(2)

            Button("返回") { requestExit() }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(LilaSTheme.lilac)
                .padding(.top, 2)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 22)
        .lilasGlassCard(cornerRadius: 26)
        .padding(.horizontal, 20)
    }

    private func startEngine(binaryURL: URL, rootURL: URL, size: CGSize, scale: CGFloat) {
        shinkiSession.start(
            gameTitle: game.title,
            engineId: game.engineId,
            frameworkName: bundledDescriptor?.frameworkName ?? game.engineId,
            binaryURL: binaryURL,
            gameRootURL: rootURL,
            gameID: game.id,
            drawableSize: size,
            scaleFactor: scale,
            encoding: game.encoding,
            customFontPath: store.resolvedFontPath(for: game)
        )
    }

    private var sessionKeepKey: String { "\(game.id)" }

    private func adoptKeptSessionIfAvailable() {
        guard adoptedSession != nil else { return }
        guard let entry = GameSessionKeeper.shared.take(key: sessionKeepKey) else { return }
        if let keptScope = entry.releaseScope {
            let freshScope = stopScopeHandler
            stopScopeHandler = keptScope
            freshScope?()
        }
        hasStartedEngine = true
        shinkiSession.setPaused(false)
        LaunchDiagnostics.log("[DSH-KEEPALIVE] adopted session for \(game.title)")
    }

    private func keepSessionForLater() -> Bool {
        guard usesLiveShinkiCore, shinkiSession.phase == .running else { return false }
        shinkiSession.setPaused(true)
        GameSessionKeeper.shared.keep(session: shinkiSession, key: sessionKeepKey, releaseScope: stopScopeHandler)
        stopScopeHandler = nil
        return true
    }

    @ViewBuilder
    private func playerSurface(rootURL: URL) -> some View {
        if game.renderMode == .webview {
            let entry = game.entryFile.isEmpty ? "index.html" : game.entryFile
            TyranoWebPlayerView(
                entryURL: rootURL.appendingPathComponent(entry),
                readAccessRoot: rootURL
            )
            .ignoresSafeArea()
        } else if let desc = bundledDescriptor, desc.isInstalled, let binURL = desc.binaryURL {
            MetalFrameCanvasView(
                aspectFill: aspectFillMode,
                onRendererReady: { renderer, initialSize, scale in
                    metalRenderer = renderer
                    if !hasStartedEngine {
                        hasStartedEngine = true
                        startEngine(binaryURL: binURL, rootURL: rootURL, size: initialSize, scale: scale)
                    }
                },
                onFrameTick: { renderer in
                    shinkiSession.pollAndUploadFrame(into: renderer)
                },
                onDrawableResize: { newSize, scale in
                    shinkiSession.updateDrawableSize(newSize, scaleFactor: scale)
                }
            )
            .ignoresSafeArea()
        } else {
            switch game.renderMode {
            case .nativeView:
                ZStack {
                    NativeMetalHostView().ignoresSafeArea()
                    stagePlaceholderOverlay(
                        badge: "Mode A · CAMetalLayer",
                        note: "此包暂未内置 \(game.engineName) 引擎框架。"
                    )
                }
            case .cpuRgba8:
                ZStack {
                    MetalFrameCanvasView().ignoresSafeArea()
                    stagePlaceholderOverlay(
                        badge: "Mode B · Metal 帧画布",
                        note: "此包暂未内置 \(game.engineName) 引擎框架。"
                    )
                }
            case .unknown, .webview:
                stagePlaceholderOverlay(
                    badge: "未识别引擎",
                    note: "当前目录未匹配到已知引擎文件头，请确认已选择游戏根目录。"
                )
            }
        }
    }

    private func mappedPixel(_ pt: CGPoint, in viewSize: CGSize) -> CGPoint? {
        metalRenderer?.mapViewPointToFramePixel(pt, in: viewSize)
    }

    #if targetEnvironment(simulator)
    private func runSimulatorAutoScriptIfConfigured() {
        let env = ProcessInfo.processInfo.environment
        let script = env["LILAS_SIM_AUTO_SCRIPT"] ?? ""
        let autoGame = env["LILAS_SIM_AUTO_GAME"] ?? ""
        guard !script.isEmpty || !autoGame.isEmpty else { return }

        let session = shinkiSession
        let renderer = metalRenderer
        Task { @MainActor in
            let mb0 = LaunchDiagnostics.currentMemoryFootprintMB()
            let src0 = renderer?.sourceSize ?? session.rasterSize
            LaunchDiagnostics.log(String(format: "[SimAuto] started source=%dx%d physFootprint=%.1f MB script=%@", Int(src0.width), Int(src0.height), mb0, script))
            guard !script.isEmpty else { return }

            let steps = script.split(separator: ";").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            for rawStep in steps {
                let parts = rawStep.split(separator: ":").map(String.init)
                guard let cmd = parts.first else { continue }
                switch cmd {
                case "click":
                    guard parts.count >= 4,
                          let delay = Double(parts[1]),
                          let nx = Double(parts[2]),
                          let ny = Double(parts[3]) else { continue }
                    if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                    let sz = (renderer?.sourceSize.width ?? 0) > 0 ? renderer!.sourceSize : (session.rasterSize.width > 0 ? session.rasterSize : CGSize(width: 1280, height: 720))
                    let fp = CGPoint(x: nx * sz.width, y: ny * sz.height)
                    renderer?.wakeHighRefreshRate()
                    session.sendPointerMove(framePixel: fp)
                    session.sendPointerButton(framePixel: fp, secondary: false, pressed: true)
                    try? await Task.sleep(nanoseconds: 55_000_000)
                    session.sendPointerMove(framePixel: fp)
                    session.sendPointerButton(framePixel: fp, secondary: false, pressed: false)
                    let mb = LaunchDiagnostics.currentMemoryFootprintMB()
                    LaunchDiagnostics.log(String(format: "[SimAuto] click (%.3f,%.3f)->(%d,%d) physFootprint=%.1f MB", nx, ny, Int(fp.x), Int(fp.y), mb))

                case "burst":
                    guard parts.count >= 6,
                          let delay = Double(parts[1]),
                          let count = Int(parts[2]),
                          let interval = Double(parts[3]),
                          let nx = Double(parts[4]),
                          let ny = Double(parts[5]) else { continue }
                    if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                    for i in 1...max(1, count) {
                        let sz = (renderer?.sourceSize.width ?? 0) > 0 ? renderer!.sourceSize : (session.rasterSize.width > 0 ? session.rasterSize : CGSize(width: 1280, height: 720))
                        let fp = CGPoint(x: nx * sz.width, y: ny * sz.height)
                        renderer?.wakeHighRefreshRate()
                        session.sendPointerMove(framePixel: fp)
                        session.sendPointerButton(framePixel: fp, secondary: false, pressed: true)
                        try? await Task.sleep(nanoseconds: 45_000_000)
                        session.sendPointerButton(framePixel: fp, secondary: false, pressed: false)
                        if i == 1 || i == count || i % 10 == 0 {
                            let mb = LaunchDiagnostics.currentMemoryFootprintMB()
                            LaunchDiagnostics.log(String(format: "[SimAuto] burst %d/%d physFootprint=%.1f MB", i, count, mb))
                        }
                        if interval > 0.045 {
                            try? await Task.sleep(nanoseconds: UInt64((interval - 0.045) * 1_000_000_000))
                        }
                    }

                case "logmem":
                    guard parts.count >= 3, let delay = Double(parts[1]) else { continue }
                    if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                    let mb = LaunchDiagnostics.currentMemoryFootprintMB()
                    let sz = renderer?.sourceSize ?? session.rasterSize
                    LaunchDiagnostics.log(String(format: "[SimAuto] mem(%@) source=%dx%d physFootprint=%.1f MB", parts[2], Int(sz.width), Int(sz.height), mb))

                default:
                    break
                }
            }
            let mbEnd = LaunchDiagnostics.currentMemoryFootprintMB()
            LaunchDiagnostics.log(String(format: "[SimAuto] done physFootprint=%.1f MB", mbEnd))
        }
    }
    #endif

    private func cleanStaleLilaSStartupStubIfNeeded(at rootURL: URL) {
        let fm = FileManager.default
        let dataXp3 = rootURL.appendingPathComponent("data.xp3")
        let startupTjs = rootURL.appendingPathComponent("startup.tjs")
        guard fm.fileExists(atPath: dataXp3.path),
              fm.fileExists(atPath: startupTjs.path),
              let content = try? String(contentsOf: startupTjs, encoding: .utf8),
              content.hasPrefix("// Auto-generated by LilaSGal") else {
            return
        }
        if (try? fm.removeItem(at: startupTjs)) != nil {
            LaunchDiagnostics.log("[krkr] Cleaned stale LilaSGal startup.tjs stub next to data.xp3")
        }
    }

    private func stagePlaceholderOverlay(badge: String, note: String) -> some View {
        VStack(spacing: 14) {
            Text(badge)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .lilasGlassCapsule(tint: LilaSTheme.lilac, interactive: false)

            Text(game.title)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)

            Text("\(game.engineName) · 编码 \(game.encoding.displayName)")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.80))

            Text(note)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.68))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)

            Text(lastGestureHint)
                .font(.caption2.monospaced())
                .foregroundStyle(LilaSTheme.lilacBright)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(.white.opacity(0.08), in: Capsule())
                .padding(.top, 4)
        }
        .padding(26)
        .lilasGlassCard(cornerRadius: 28, tint: nil, interactive: false)
        .padding(.horizontal, 24)
    }

    private var inGameControlSheet: some View {
        NavigationStack {
            List {
                Section("当前会话") {
                    LabeledContent("游戏", value: shinkiSession.windowTitle.isEmpty ? game.title : shinkiSession.windowTitle)
                    LabeledContent("识别引擎", value: game.engineName)
                    if debugEnabled {
                        LabeledContent("渲染模式", value: usesLiveShinkiCore ? "Metal" : game.renderMode.label)
                        LabeledContent("渲染管线", value: metalRenderer?.lastPipelineError ?? "正常")
                    }
                    LabeledContent("文本编码", value: game.encoding.displayName)
                    Picker("屏幕方向", selection: $orientationPrefRaw) {
                        ForEach(PlayerOrientationPreference.allCases) { option in
                            Text(option.label).tag(option.rawValue)
                        }
                    }
                    Toggle("铺满全屏（裁切留边）", isOn: $aspectFillMode)
                    Toggle("游玩时防止自动锁屏", isOn: $keepScreenAwake)
                }

                if !shinkiSession.coreMenuItems.isEmpty {
                    Section("引擎快捷控制") {
                        ForEach(shinkiSession.coreMenuItems) { item in
                            Button {
                                LilaSHaptics.light()
                                showInGameMenu = false
                                metalRenderer?.wakeHighRefreshRate()
                                shinkiSession.invokeMenuControl(item.control)
                            } label: {
                                Label(item.label, systemImage: item.systemImageName)
                            }
                        }
                    }
                }

                Section("快捷操作") {
                    if debugEnabled {
                        Button {
                            showInGameMenu = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                showDiagnosticsLog = true
                            }
                        } label: {
                            Label("查看 / 导出启动诊断日志", systemImage: "doc.text.magnifyingglass")
                        }
                    }
                    Button {
                        store.backupSaves(for: game)
                    } label: {
                        Label("立即备份存档快照", systemImage: "externaldrive.badge.plus")
                    }
                    if game.engineId == "krkr" {
                        Button {
                            store.fixStartupTjs(for: game)
                        } label: {
                            Label("检查并补全 startup.tjs", systemImage: "wrench.and.screwdriver")
                        }
                    }
                }

                Section("悬浮球") {
                    FloatingMenuPreferences()
                }

                Section("手势与手柄说明") {
                    if let controllerName = gamepad.connectedName {
                        LabeledContent("已连蓝牙手柄", value: controllerName)
                    }
                    LabeledContent("悬浮球轻点 / 长按", value: "圆形快捷球 / 完整控制")
                    LabeledContent("单指轻点 / 滑动", value: "左键点击 / 推进剧情 / 拖拽")
                    LabeledContent("双指轻点", value: "右键菜单")
                    LabeledContent("双指上下滑", value: "鼠标滚轮 / 查看历史记录")
                    LabeledContent("三指轻点 / 手柄 Menu", value: "呼出本控制面板")
                    LabeledContent("手柄 A / B / X / Y", value: "推进 / 右键 / 快存 / 按住快进")
                }

                Section {
                    Button(role: .destructive) {
                        requestExit()
                    } label: {
                        Label("退出当前游戏", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }
            }
            .navigationTitle("游玩控制")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("继续") { showInGameMenu = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
