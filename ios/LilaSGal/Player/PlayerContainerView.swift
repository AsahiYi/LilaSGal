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
    @AppStorage("lilas.appearanceMode") private var appearanceRaw: String = AppearanceMode.system.rawValue
    @AppStorage("lilas.player.aspectFill") private var aspectFillMode = false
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
                    shinkiSession.setPaused(showing)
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

// MARK: - Unified Option 2A LilaS Brand Game Loading Stage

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
            ? Color(red: 0.44, green: 0.33, blue: 0.68).opacity(0.72)
            : Color(red: 0.80, green: 0.70, blue: 0.98).opacity(0.68)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            (isLight ? Color.white : Color.black)
                .ignoresSafeArea()

            VStack(spacing: 14) {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    LilaSBreathingBlossomCanvas(time: t, isLight: isLight)
                        .frame(width: 118, height: 118)
                }

                VStack(spacing: 6) {
                    Text("LilaS")
                        .font(.system(size: 12, weight: .medium, design: .serif))
                        .italic()
                        .tracking(1.4)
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
            .frame(maxWidth: .infinity, maxHeight: .infinity)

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

private struct LilaSBreathingBlossomCanvas: View {
    let time: TimeInterval
    let isLight: Bool

    var body: some View {
        Canvas { context, size in
            let cx = size.width * 0.5
            let cy = size.height * 0.5
            let center = CGPoint(x: cx, y: cy)
            let phase = time * 1.55
            let breath = 0.5 + 0.5 * sin(phase)

            // 1. Soft radial lilac aura
            let glowR = size.width * (0.42 + 0.08 * breath)
            let glowAlpha = isLight ? (0.14 + 0.08 * breath) : (0.20 + 0.12 * breath)
            let glowGrad = Gradient(colors: [
                Color(red: 0.62, green: 0.45, blue: 0.98, opacity: glowAlpha),
                Color(red: 0.62, green: 0.45, blue: 0.98, opacity: 0),
            ])
            let glowRect = CGRect(x: cx - glowR, y: cy - glowR, width: glowR * 2, height: glowR * 2)
            context.fill(
                Path(ellipseIn: glowRect),
                with: .radialGradient(glowGrad, center: center, startRadius: 2, endRadius: glowR)
            )

            // 2. Gentle expanding ripple ring
            let rippleProgress = (time * 0.42).truncatingRemainder(dividingBy: 1.0)
            let rippleR = 16.0 + rippleProgress * 36.0
            let rippleAlpha = pow(1.0 - rippleProgress, 1.7) * (isLight ? 0.34 : 0.42)
            let rippleColor = isLight
                ? Color(red: 0.54, green: 0.36, blue: 0.92, opacity: rippleAlpha)
                : Color(red: 0.88, green: 0.80, blue: 1.00, opacity: rippleAlpha)
            let rippleRect = CGRect(x: cx - rippleR, y: cy - rippleR, width: rippleR * 2, height: rippleR * 2)
            context.stroke(Path(ellipseIn: rippleRect), with: .color(rippleColor), lineWidth: 1.1)

            // 3. Five-petal early-spring lilac blossom
            let blossomScale = CGFloat(0.94 + 0.08 * breath)
            let blossomRotation = sin(phase * 0.5) * 0.10
            let petalTopColor = isLight
                ? Color(red: 0.55, green: 0.38, blue: 0.94, opacity: 0.84)
                : Color(red: 0.96, green: 0.92, blue: 1.00, opacity: 0.92)
            let petalBaseColor = isLight
                ? Color(red: 0.76, green: 0.63, blue: 0.99, opacity: 0.42)
                : Color(red: 0.64, green: 0.46, blue: 0.98, opacity: 0.46)
            let rimColor = isLight
                ? Color(red: 0.46, green: 0.29, blue: 0.86, opacity: 0.72)
                : Color.white.opacity(0.76)

            for idx in 0..<5 {
                let angle = Double(idx) * (.pi * 2.0 / 5.0) - .pi * 0.5 + blossomRotation
                let localPulse = 0.97 + 0.05 * sin(phase + Double(idx) * 0.7)
                var c = context
                c.translateBy(x: cx, y: cy)
                c.rotate(by: .radians(angle))
                c.scaleBy(x: blossomScale * CGFloat(localPulse), y: blossomScale * CGFloat(localPulse))

                var petal = Path()
                petal.move(to: CGPoint(x: 0, y: -3.0))
                petal.addQuadCurve(to: CGPoint(x: 0, y: -30.0), control: CGPoint(x: -13.0, y: -16.5))
                petal.addQuadCurve(to: CGPoint(x: 0, y: -3.0), control: CGPoint(x: 13.0, y: -16.5))
                petal.closeSubpath()

                c.fill(
                    petal,
                    with: .linearGradient(
                        Gradient(colors: [petalTopColor, petalBaseColor]),
                        startPoint: CGPoint(x: 0, y: -30),
                        endPoint: CGPoint(x: 0, y: -3)
                    )
                )
                c.stroke(petal, with: .color(rimColor), lineWidth: 0.85)
            }

            // 4. Luminous blossom heart + floating dew sparks
            let coreR: CGFloat = 3.2
            let coreColor = isLight
                ? Color(red: 0.48, green: 0.30, blue: 0.88, opacity: 0.92)
                : Color.white.opacity(0.96)
            context.fill(
                Path(ellipseIn: CGRect(x: cx - coreR, y: cy - coreR, width: coreR * 2, height: coreR * 2)),
                with: .color(coreColor)
            )

            for sparkIdx in 0..<2 {
                let sp = ((time * 0.36) + Double(sparkIdx) * 0.5).truncatingRemainder(dividingBy: 1.0)
                let sx = cx + CGFloat(sparkIdx == 0 ? 22.0 : -20.0) + CGFloat(sin(sp * .pi * 2) * 5.0)
                let sy = cy + 10.0 - CGFloat(sp * 36.0)
                let sa = sin(sp * .pi) * (isLight ? 0.55 : 0.72)
                let sr: CGFloat = sparkIdx == 0 ? 2.1 : 1.6
                context.fill(
                    Path(ellipseIn: CGRect(x: sx - sr, y: sy - sr, width: sr * 2, height: sr * 2)),
                    with: .color(coreColor.opacity(sa))
                )
            }
        }
        .allowsHitTesting(false)
    }
}
