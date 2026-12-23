import SwiftUI
import UIKit

struct PlayerContainerView: View {
    let game: GameItem
    @ObservedObject var store: GameLibraryStore
    private let adoptedSession: ShinkiEngineSession?
    let bundledDescriptor: BundledEngineDescriptor?

    init(game: GameItem, store: GameLibraryStore, adoptedSession: ShinkiEngineSession? = nil) {
        self.game = game
        self._store = ObservedObject(wrappedValue: store)
        self.bundledDescriptor = EngineRegistry.descriptor(for: game.engineId)
        let validAdopted: ShinkiEngineSession? = {
            guard let candidate = adoptedSession else { return nil }
            if candidate.phase == .running || candidate.phase == .paused {
                return candidate
            }
            GameSessionKeeper.shared.drop()
            return nil
        }()
        self.adoptedSession = validAdopted
        self._shinkiSession = StateObject(wrappedValue: validAdopted ?? ShinkiEngineSession())
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appLanguage) private var lang
    @State private var exiting = false
    @StateObject var shinkiSession: ShinkiEngineSession
    @StateObject private var gamepad = GamepadInputBridge()
    @State var metalRenderer: MetalFrameRenderer?
    @State private var showInGameMenu = false
    @State private var showQuickMenu = false
    @State private var showDiagnosticsLog = false
    @State private var showCompatibilityDoctor = false
    @State private var doctorRuntimeError: String? = nil
    @AppStorage("lilas.appearanceMode") private var appearanceRaw: String = AppearanceMode.system.rawValue
    @AppStorage("lilas.player.aspectFill") private var aspectFillMode = false
    @AppStorage(MetalUpscaleMode.preferenceKey) private var upscaleModeRaw: String = MetalUpscaleMode.native.rawValue
    @AppStorage("lilas.player.orientation") private var orientationPrefRaw: String = PlayerOrientationPreference.landscape.rawValue
    @AppStorage("lilas.player.keepScreenAwake") private var keepScreenAwake = true
    @AppStorage("lilas.ball.quickSaveLoad") private var ballShowQuickSaveLoad = false
    @AppStorage("lilas.ball.autoSkip") private var ballShowAutoSkip = false
    @AppStorage(LaunchDiagnostics.preference) private var debugEnabled = false
    @State private var sessionStartDate = Date()
    @State var resolvedRootURL: URL?
    @State private var stopScopeHandler: (() -> Void)?
    @State private var lastGestureHint: String = "三指轻点呼出菜单"
    @State private var hasStartedEngine = false

    #if targetEnvironment(simulator)
    @State var hasScheduledSimScript = false
    @State var keptAliveOnceTested = false
    @State var simReopenRemaining: Int = Int(ProcessInfo.processInfo.environment["LILAS_SIM_REOPEN_LOOP"] ?? "") ?? 0
    #endif

    private var orientationPreference: PlayerOrientationPreference {
        PlayerOrientationPreference(rawValue: orientationPrefRaw) ?? .landscape
    }

    private var upscaleMode: MetalUpscaleMode {
        MetalUpscaleMode(rawValue: upscaleModeRaw) ?? .native
    }

    private var isLightLoadingStage: Bool {
        let mode = AppearanceMode(rawValue: appearanceRaw) ?? .system
        switch mode {
        case .light: return true
        case .dark: return false
        case .system: return colorScheme == .light
        }
    }

    private var usesLiveShinkiCore: Bool {
        game.renderMode != .webview && (bundledDescriptor?.isInstalled == true)
    }

    private var shouldCaptureGameTouches: Bool {
        guard game.renderMode != .webview,
              !showInGameMenu,
              !showQuickMenu,
              !showDiagnosticsLog,
              !showCompatibilityDoctor,
              shinkiSession.activeModal == nil else {
            return false
        }
        return usesLiveShinkiCore ? (shinkiSession.phase == .running) : true
    }

    private func quickActionTitle(for rawLabel: String) -> String {
        let trimmed = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed.lowercased() {
        case "enter text", "enter game text", "text input", "input text", "keyboard", "input": return lang.t("输入")
        case "enter", "return", "confirm", "ok": return lang.t("确认")
        case "space": return lang.t("空格")
        case "escape", "esc", "cancel": return lang.t("取消")
        case "quick save", "quicksave", "q.save", "qsave": return lang.t("快存")
        case "quick load", "quickload", "q.load", "qload": return lang.t("快读")
        case "save": return lang.t("存档")
        case "load": return lang.t("读档")
        case "auto", "auto read", "auto mode": return lang.t("自动")
        case "skip", "fast skip", "fast forward": return lang.t("快进")
        case "backlog", "history", "log": return lang.t("历史")
        case "menu", "system menu", "config", "settings": return lang.t("系统")
        case "hide", "hide ui", "hide text", "hide window": return lang.t("隐藏")
        default:
            if trimmed.allSatisfy(\.isASCII) && trimmed.count <= 5 {
                return trimmed
            }
            return String(trimmed.prefix(4))
        }
    }

    private func quickActionIcon(for item: EngineSessionMenuItem) -> String {
        if item.systemImageName != "sparkles" {
            return item.systemImageName
        }
        switch item.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "enter text", "enter game text", "text input", "input text", "keyboard", "input": return "keyboard"
        case "enter", "return", "confirm", "ok": return "return"
        case "space": return "space"
        case "escape", "esc", "cancel": return "escape"
        case "hide", "hide ui", "hide text", "hide window": return "eye.slash"
        default: return item.systemImageName
        }
    }

    private var floatingQuickActions: [FloatingQuickAction] {
        var actions: [FloatingQuickAction] = [
            FloatingQuickAction(
                id: "rightClick",
                title: lang.t("右键"),
                systemImage: "cursorarrow.click.2"
            ) {
                triggerSyntheticRightClick()
            },
            FloatingQuickAction(
                id: "aspectFill",
                title: aspectFillMode ? lang.t("适应") : lang.t("铺满"),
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
                    title: lang.t("快存"),
                    systemImage: "bolt.badge.a"
                ) {
                    triggerQuickSave()
                }
            )
            actions.append(
                FloatingQuickAction(
                    id: "quickLoad",
                    title: lang.t("快读"),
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
                    title: lang.t("自动"),
                    systemImage: "play.circle"
                ) {
                    triggerAutoRead()
                }
            )
            actions.append(
                FloatingQuickAction(
                    id: "fastSkip",
                    title: lang.t("快进"),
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
                    title: quickActionTitle(for: primaryCoreItem.label),
                    systemImage: quickActionIcon(for: primaryCoreItem)
                ) {
                    metalRenderer?.wakeHighRefreshRate()
                    shinkiSession.invokeMenuControl(primaryCoreItem.control)
                }
            )
        }
        actions.append(
            FloatingQuickAction(
                id: "fullMenu",
                title: lang.t("菜单"),
                systemImage: "slider.horizontal.3"
            ) {
                showInGameMenu = true
            }
        )
        actions.append(
            FloatingQuickAction(
                id: "exit",
                title: lang.t("退出"),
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
                                    if !usesLiveShinkiCore {
                                        lastGestureHint = "左键按下 (\(Int(pt.x)), \(Int(pt.y)))"
                                    }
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
                                    if !usesLiveShinkiCore {
                                        lastGestureHint = "左键推进 (\(Int(pt.x)), \(Int(pt.y)))"
                                    }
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
                                    if !usesLiveShinkiCore {
                                        lastGestureHint = "右键菜单"
                                    }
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
                                    if !usesLiveShinkiCore {
                                        lastGestureHint = dy > 0 ? "滚轮向上（历史记录）" : "滚轮向下"
                                    }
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
            if !usesLiveShinkiCore || shinkiSession.phase == .running || shinkiSession.phase == .paused {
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
                    let prevScope = stopScopeHandler
                    resolvedRootURL = resolved.url
                    stopScopeHandler = resolved.stopScope
                    prevScope?()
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
                if showing {
                    gamepad.releaseHeldInputs()
                }
                if !exiting && usesLiveShinkiCore {
                    shinkiSession.setPaused(showing || showCompatibilityDoctor)
                }
            }
            .onChange(of: showCompatibilityDoctor) { _, showing in
                if showing {
                    gamepad.releaseHeldInputs()
                }
                if !exiting && usesLiveShinkiCore {
                    shinkiSession.setPaused(showing || showInGameMenu)
                }
            }
            #if targetEnvironment(simulator)
            .onChange(of: shinkiSession.phase) { _, newPhase in
                handleSimulatorPhaseChange(newPhase)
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
            .sheet(isPresented: $showCompatibilityDoctor, onDismiss: sheetClosed) {
                CompatibilityDoctorSheet(
                    game: Binding(
                        get: { store.games.first(where: { $0.id == game.id }) ?? game },
                        set: { store.updateGame($0) }
                    ),
                    store: store,
                    runtimeError: doctorRuntimeError
                )
            }
    }

    private func triggerSyntheticClick(secondary: Bool, holdSeconds: Double) {
        metalRenderer?.wakeHighRefreshRate()
        let src = currentFrameSize()
        let center = CGPoint(x: src.width * 0.5, y: src.height * 0.5)
        shinkiSession.sendPointerMove(framePixel: center)
        shinkiSession.sendPointerButton(framePixel: center, secondary: secondary, pressed: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + holdSeconds) {
            shinkiSession.sendPointerButton(framePixel: center, secondary: secondary, pressed: false)
        }
    }

    private func triggerSyntheticRightClick() {
        triggerSyntheticClick(secondary: true, holdSeconds: 0.05)
    }

    private func triggerSyntheticAdvance() {
        triggerSyntheticClick(secondary: false, holdSeconds: 0.045)
    }

    private func triggerKeyTap(_ physicalKey: String, holdSeconds: Double = 0.06) {
        metalRenderer?.wakeHighRefreshRate()
        shinkiSession.sendKey(physicalKey: physicalKey, pressed: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + holdSeconds) {
            shinkiSession.sendKey(physicalKey: physicalKey, pressed: false)
        }
    }

    private func triggerCoreMenuOrKey(icon: Int32, fallbackKey: String, holdSeconds: Double = 0.06) {
        if let item = shinkiSession.coreMenuItems.first(where: { Int32($0.icon) == icon }) {
            metalRenderer?.wakeHighRefreshRate()
            shinkiSession.invokeMenuControl(item.control)
        } else {
            triggerKeyTap(fallbackKey, holdSeconds: holdSeconds)
        }
    }

    private func triggerQuickSave() {
        triggerCoreMenuOrKey(icon: ShinkiEmuMENU_ICON_QUICK_SAVE, fallbackKey: "F2")
    }

    private func triggerQuickLoad() {
        triggerCoreMenuOrKey(icon: ShinkiEmuMENU_ICON_QUICK_LOAD, fallbackKey: "F3")
    }

    private func triggerAutoRead() {
        triggerCoreMenuOrKey(icon: ShinkiEmuMENU_ICON_AUTO, fallbackKey: "KeyA")
    }

    private func triggerSkipPulse() {
        triggerCoreMenuOrKey(icon: ShinkiEmuMENU_ICON_SKIP, fallbackKey: "ControlLeft", holdSeconds: 0.35)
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
        gamepad.releaseHeldInputs()
        showQuickMenu = false
        if showInGameMenu || showDiagnosticsLog || showCompatibilityDoctor {
            showInGameMenu = false
            showDiagnosticsLog = false
            showCompatibilityDoctor = false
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
        case .idle, .loading:
            LilaSGameLoadingStage(
                gameTitle: game.title,
                isLight: isLightLoadingStage,
                backLabel: lang.t("返回"),
                onBack: { requestExit() }
            )
            .transition(.opacity)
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
                HStack(spacing: 10) {
                    Button {
                        LilaSHaptics.light()
                        doctorRuntimeError = reason
                        showCompatibilityDoctor = true
                    } label: {
                        Label(lang.t("兼容体检 / AI 提示词"), systemImage: "stethoscope")
                    }
                    .buttonStyle(.bordered)
                    if debugEnabled {
                        Button(lang.t("查看日志")) { showDiagnosticsLog = true }.buttonStyle(.bordered)
                    }
                    Button(lang.t("返回游戏库")) { requestExit() }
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

    func startEngine(binaryURL: URL, rootURL: URL, size: CGSize, scale: CGFloat) {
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

    func adoptKeptSessionIfAvailable() {
        guard adoptedSession != nil else { return }
        guard shinkiSession.phase == .running || shinkiSession.phase == .paused else { return }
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

    func keepSessionForLater() -> Bool {
        guard usesLiveShinkiCore,
              shinkiSession.phase == .running || shinkiSession.phase == .paused else {
            return false
        }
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
                readAccessRoot: rootURL,
                gameTitle: game.title,
                engineId: game.engineId
            )
            .ignoresSafeArea()
        } else if let desc = bundledDescriptor, desc.isInstalled, let binURL = desc.binaryURL {
            MetalFrameCanvasView(
                aspectFill: aspectFillMode,
                upscaleMode: upscaleMode,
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
                        if usesLiveShinkiCore {
                            LabeledContent("当前滤镜", value: metalRenderer?.activeUpscaleSummary ?? upscaleMode.label)
                        }
                    }
                    LabeledContent("文本编码", value: game.encoding.displayName)
                    Picker("屏幕方向", selection: $orientationPrefRaw) {
                        ForEach(PlayerOrientationPreference.allCases) { option in
                            Text(option.label).tag(option.rawValue)
                        }
                    }
                    if usesLiveShinkiCore {
                        Picker(lang.t("画质增强"), selection: $upscaleModeRaw) {
                            ForEach(MetalUpscaleMode.allCases) { mode in
                                Text(lang.t(mode.label)).tag(mode.rawValue)
                            }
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
                    Button {
                        doctorRuntimeError = nil
                        showInGameMenu = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            showCompatibilityDoctor = true
                        }
                    } label: {
                        Label(lang.t("兼容体检 / AI 提示词"), systemImage: "stethoscope")
                    }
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

// MARK: - Unified LilaS Artwork Game Loading Stage (03 Light Five-Petal Seal + 01 Dark Lilac Wreath)

private struct LilaSGameLoadingStage: View {
    let gameTitle: String
    let isLight: Bool
    let backLabel: String
    let onBack: () -> Void

    private var titleForeground: Color {
        isLight
            ? Color(red: 0.14, green: 0.11, blue: 0.22)
            : Color.white.opacity(0.94)
    }

    private var whisperForeground: Color {
        isLight
            ? Color(red: 0.44, green: 0.33, blue: 0.68).opacity(0.76)
            : Color(red: 0.80, green: 0.70, blue: 0.98).opacity(0.72)
    }

    var body: some View {
        ZStack {
            (isLight ? Color.white : Color.black)
                .ignoresSafeArea()

            VStack(spacing: 14) {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    let breath = 0.5 + 0.5 * sin(t * 1.45)
                    ZStack {
                        // Soft ambient lilac halo behind the transparent hand-drawn emblem
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        Color(red: 0.64, green: 0.48, blue: 0.95)
                                            .opacity(isLight ? (0.10 + 0.06 * breath) : (0.18 + 0.10 * breath)),
                                        Color(red: 0.64, green: 0.48, blue: 0.95).opacity(0),
                                    ],
                                    center: .center,
                                    startRadius: 6,
                                    endRadius: 82
                                )
                            )
                            .frame(width: 164, height: 164)
                            .scaleEffect(0.94 + 0.08 * breath)

                        if isLight {
                            // Light stage: 03 Minimal five-petal lilac star-arc emblem (gentle breathing & sway)
                            Image("GameLoadingLight")
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .frame(width: 148, height: 148)
                                .scaleEffect(0.965 + 0.05 * breath)
                                .rotationEffect(.degrees(sin(t * 0.75) * 3.2))
                                .opacity(0.92 + 0.08 * breath)
                        } else {
                            // Dark stage: 01 Night hand-drawn watercolor lilac wreath (graceful slow rotation & glow)
                            Image("GameLoadingDark")
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .frame(width: 156, height: 156)
                                .rotationEffect(.degrees((t * 12.0).truncatingRemainder(dividingBy: 360.0)))
                                .scaleEffect(0.97 + 0.04 * breath)
                                .opacity(0.90 + 0.10 * breath)
                        }
                    }
                    .frame(width: 164, height: 164)
                }

                VStack(spacing: 6) {
                    Text("LilaS")
                        .font(.system(size: 12, weight: .medium, design: .serif))
                        .italic()
                        .tracking(1.6)
                        .foregroundStyle(whisperForeground)

                    Text(gameTitle)
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundStyle(titleForeground)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .frame(maxWidth: 400)
                }
            }
            .padding(.horizontal, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topLeading) {
            Button {
                LilaSHaptics.light()
                onBack()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .bold))
                    Text(backLabel)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(titleForeground)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .lilasGlassCapsule(
                    tint: isLight ? LilaSTheme.lilac.opacity(0.10) : nil,
                    interactive: true
                )
            }
            .buttonStyle(ScalePressButtonStyle(pressedScale: 0.94))
            .padding(.top, 14)
            .padding(.leading, 18)
        }
    }
}
