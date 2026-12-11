import QuartzCore
import SwiftUI
import UIKit
import WebKit

/// Mode C host view: isolated local WKWebView for TyranoScript HTML5 visual novels.
struct TyranoWebPlayerView: UIViewRepresentable {
    let entryURL: URL
    let readAccessRoot: URL

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.loadFileURL(entryURL, allowingReadAccessTo: readAccessRoot)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// Interactive touch & gesture overlay:
/// - 1-finger touch down / drag / up -> real primary pointer (click, hover, drag sliders)
/// - 2-finger tap -> secondary click (right-click game menu)
/// - 2-finger vertical drag -> mouse wheel (backlog scroll)
/// - 3-finger tap -> open LilaSGal in-game control menu
final class TouchOverlayUIView: UIView {
    var onPrimaryDown: ((CGPoint, CGSize) -> Void)?
    var onPrimaryMove: ((CGPoint, CGSize) -> Void)?
    var onPrimaryUp: ((CGPoint, CGSize) -> Void)?
    var onPrimaryCancel: (() -> Void)?
    var onSecondaryTap: ((CGPoint, CGSize) -> Void)?
    var onWheelDelta: ((CGFloat, CGPoint, CGSize) -> Void)?
    var onOpenMenu: (() -> Void)?
    var topRightExclusionSize: CGSize = CGSize(width: 88, height: 88)
    var isInputEnabled: Bool = true {
        didSet {
            if !isInputEnabled {
                cancelPendingPrimaryUp()
                if activeSingleTouch != nil {
                    activeSingleTouch = nil
                    onPrimaryCancel?()
                }
            }
        }
    }

    private var activeSingleTouch: UITouch?
    private var primaryDownTimestamp: CFTimeInterval = 0
    private var pendingPrimaryUp: (point: CGPoint, size: CGSize, workItem: DispatchWorkItem)?
    private var lastPanY: CGFloat = 0

    deinit {
        pendingPrimaryUp?.workItem.cancel()
    }

    private func flushPendingPrimaryUpIfNeeded() {
        guard let pending = pendingPrimaryUp else { return }
        pendingPrimaryUp = nil
        pending.workItem.cancel()
        onPrimaryUp?(pending.point, pending.size)
    }

    private func cancelPendingPrimaryUp() {
        pendingPrimaryUp?.workItem.cancel()
        pendingPrimaryUp = nil
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isInputEnabled else { return nil }
        let topInset = safeAreaInsets.top
        let rightInset = safeAreaInsets.right
        let exclusionRect = CGRect(
            x: bounds.width - rightInset - topRightExclusionSize.width,
            y: 0,
            width: topRightExclusionSize.width + rightInset,
            height: topInset + topRightExclusionSize.height
        )
        if exclusionRect.contains(point) {
            return nil
        }
        return super.hitTest(point, with: event)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true

        let tap2 = UITapGestureRecognizer(target: self, action: #selector(handleTap2(_:)))
        tap2.numberOfTouchesRequired = 2
        tap2.cancelsTouchesInView = true

        let tap3 = UITapGestureRecognizer(target: self, action: #selector(handleTap3(_:)))
        tap3.numberOfTouchesRequired = 3
        tap3.cancelsTouchesInView = true

        let pan2 = UIPanGestureRecognizer(target: self, action: #selector(handlePan2(_:)))
        pan2.minimumNumberOfTouches = 2
        pan2.maximumNumberOfTouches = 2
        pan2.cancelsTouchesInView = true

        tap2.require(toFail: tap3)
        addGestureRecognizer(tap2)
        addGestureRecognizer(tap3)
        addGestureRecognizer(pan2)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let allCount = event?.allTouches?.count ?? touches.count
        if allCount > 1 {
            cancelPendingPrimaryUp()
            if activeSingleTouch != nil {
                activeSingleTouch = nil
                onPrimaryCancel?()
            }
            return
        }
        guard let touch = touches.first else { return }
        flushPendingPrimaryUpIfNeeded()
        activeSingleTouch = touch
        primaryDownTimestamp = CACurrentMediaTime()
        onPrimaryDown?(touch.location(in: self), bounds.size)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracked = activeSingleTouch, touches.contains(tracked) else { return }
        onPrimaryMove?(tracked.location(in: self), bounds.size)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracked = activeSingleTouch, touches.contains(tracked) else { return }
        let pt = tracked.location(in: self)
        let sz = bounds.size
        activeSingleTouch = nil

        // Ensure quick taps span at least ~2 engine frames (~38ms) so KAG/ButtonLayer
        // processes hover/mouseDown before mouseUp + onClick instead of collapsing into 0ms.
        let minHoldSec: CFTimeInterval = 0.038
        let elapsed = CACurrentMediaTime() - primaryDownTimestamp
        if elapsed < minHoldSec {
            let delay = minHoldSec - elapsed
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.pendingPrimaryUp = nil
                self.onPrimaryUp?(pt, sz)
            }
            pendingPrimaryUp = (pt, sz, item)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        } else {
            onPrimaryUp?(pt, sz)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        cancelPendingPrimaryUp()
        guard activeSingleTouch != nil else { return }
        activeSingleTouch = nil
        onPrimaryCancel?()
    }

    @objc private func handleTap2(_ g: UITapGestureRecognizer) {
        onSecondaryTap?(g.location(in: self), bounds.size)
    }

    @objc private func handleTap3(_ g: UITapGestureRecognizer) {
        onOpenMenu?()
    }

    @objc private func handlePan2(_ g: UIPanGestureRecognizer) {
        let y = g.translation(in: self).y
        if g.state == .began {
            lastPanY = y
        } else if g.state == .changed {
            let dy = y - lastPanY
            if abs(dy) >= 16 {
                onWheelDelta?(dy, g.location(in: self), bounds.size)
                lastPanY = y
            }
        }
    }
}

struct MinimalGestureCaptureView: UIViewRepresentable {
    var isInputEnabled: Bool = true
    var onPrimaryDown: (CGPoint, CGSize) -> Void
    var onPrimaryMove: (CGPoint, CGSize) -> Void
    var onPrimaryUp: (CGPoint, CGSize) -> Void
    var onPrimaryCancel: () -> Void
    var onSecondaryTap: (CGPoint, CGSize) -> Void
    var onWheelDelta: (CGFloat, CGPoint, CGSize) -> Void
    var onOpenMenu: () -> Void

    func makeUIView(context: Context) -> TouchOverlayUIView {
        let view = TouchOverlayUIView()
        applyCallbacks(to: view)
        return view
    }

    func updateUIView(_ uiView: TouchOverlayUIView, context: Context) {
        applyCallbacks(to: uiView)
    }

    private func applyCallbacks(to view: TouchOverlayUIView) {
        view.isInputEnabled = isInputEnabled
        view.onPrimaryDown = onPrimaryDown
        view.onPrimaryMove = onPrimaryMove
        view.onPrimaryUp = onPrimaryUp
        view.onPrimaryCancel = onPrimaryCancel
        view.onSecondaryTap = onSecondaryTap
        view.onWheelDelta = onWheelDelta
        view.onOpenMenu = onOpenMenu
    }
}

struct PlayerContainerView: View {
    let game: GameItem
    @ObservedObject var store: GameLibraryStore
    // [DSH-KEEPALIVE] session handed over from the previous (paused) play-through, if any
    private let adoptedSession: ShinkiEngineSession?

    init(game: GameItem, store: GameLibraryStore, adoptedSession: ShinkiEngineSession? = nil) {
        self.game = game
        self._store = ObservedObject(wrappedValue: store)
        self.adoptedSession = adoptedSession
        self._shinkiSession = StateObject(wrappedValue: adoptedSession ?? ShinkiEngineSession())
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    // [Muse 2026-12-11] 原文：@StateObject private var shinkiSession = ShinkiEngineSession()；原因：声明处给了默认值，init 里又用 StateObject(wrappedValue:) 赋值，两处初始化冲突，改为只在 init 赋值。
    // @StateObject private var shinkiSession = ShinkiEngineSession()
    @StateObject private var shinkiSession: ShinkiEngineSession
    @ObservedObject private var diagFeed = LaunchDiagnosticsFeed.shared
    @State private var metalRenderer: MetalFrameRenderer?
    @State private var showInGameMenu = false
    @State private var showDiagnosticsLog = false
    // [Muse 2026-12-11] 0.2.7: ONS open() returns immediately (engine
    // loads on its own thread), so phase flips to .running before the
    // [INFO][ons] lines arrive and the loading card (the only place the
    // live log feed was shown) disappears -- Yi saw no debug logs for ONS
    // while krkr's synchronous open kept the card up. Keep the recent-log
    // overlay for a few seconds after .running so every engine's startup
    // logs are visible the same way.
    @State private var showStartupDiagnostics = false
    @State private var copiedDebugHint = false
    @State private var aspectFillMode = false
    @AppStorage("lilas.player.orientation") private var orientationPrefRaw: String = PlayerOrientationPreference.landscape.rawValue
    // [DSH-AUTO-MODAL 20261208] 自动确认「提示类」游戏弹窗（默认关，设置里开关）
    @AppStorage("lilas.player.autoConfirmInfoModal") private var autoConfirmInfoModal = false
    @State private var sessionStartDate = Date()
    @State private var resolvedRootURL: URL?
    @State private var stopScopeHandler: (() -> Void)?
    @State private var lastGestureHint: String = "三指轻点呼出菜单"
    @State private var hasStartedEngine = false
    #if targetEnvironment(simulator)
    @State private var hasScheduledSimScript = false
    /// [DSH-KEEPALIVE-TEST] one-shot guard for the simulator keep/adopt exercise
    @State private var keptAliveOnceTested = false
    /// [DSH-SIM-LOOP] 剩余自动「退回→再进」轮数（仅模拟器，环境变量 LILAS_SIM_REOPEN_LOOP 指定）
    @State private var simReopenRemaining: Int = {
        #if targetEnvironment(simulator)
        return Int(ProcessInfo.processInfo.environment["LILAS_SIM_REOPEN_LOOP"] ?? "") ?? 0
        #else
        return 0
        #endif
    }()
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
              !showDiagnosticsLog,
              shinkiSession.activeModal == nil else {
            return false
        }
        if usesLiveShinkiCore {
            return shinkiSession.phase == .running
        }
        return true
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            OrientationLifecycleHost(preference: orientationPreference)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)

            if let rootURL = resolvedRootURL {
                playerSurface(rootURL: rootURL)
                    .overlay {
                        // Full-screen touch & minimalist gesture overlay scoped strictly to the canvas.
                        // `TouchOverlayUIView.hitTest` yields the top-right safe-area menu zone and
                        // yields completely while overlays/menus/alerts are visible.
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
                    Button("返回游戏库") { dismiss() }
                        .buttonStyle(.borderedProminent)
                }
                .padding()
            }

            // Live engine status overlays (loading / failed / finished)
            if usesLiveShinkiCore {
                liveEngineOverlay
                    .zIndex(50)
            }

            if showStartupDiagnostics && !diagFeed.recentLines.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(diagFeed.recentLines.suffix(6).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 10, weight: .regular, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.88))
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(10)
                .frame(maxWidth: 520, alignment: .leading)
                .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.bottom, 54)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .allowsHitTesting(false)
                .zIndex(60)
            }
        }
        .overlay(alignment: .topTrailing) {
            // Always-reachable Liquid Glass corner menu button (protected by TouchOverlayUIView.hitTest)
            Button {
                LilaSHaptics.light()
                LaunchDiagnostics.log("[UI] In-game menu button tapped")
                showInGameMenu = true
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .lilasGlassCapsule(tint: nil, interactive: true)
            }
            .buttonStyle(ScalePressButtonStyle(pressedScale: 0.90))
            .padding(.top, 10)
            .padding(.trailing, 14)
            .accessibilityLabel("游玩控制菜单")
            .zIndex(100)
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            let pref = orientationPreference
            AppOrientationController.applyPlayerOrientation(pref)
            Task { @MainActor in
                AppOrientationController.applyPlayerOrientation(pref)
            }
            sessionStartDate = Date()
            store.markPlayed(game)
            if let resolved = store.resolveGameURL(for: game) {
                resolvedRootURL = resolved.url
                stopScopeHandler = resolved.stopScope
                if game.engineId == "krkr" {
                    cleanStaleLilaSStartupStubIfNeeded(at: resolved.url)
                }
            }
            // [DSH-KEEPALIVE] reuse a paused session for the same game instead of re-initialising
            adoptKeptSessionIfAvailable()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            AppOrientationController.restoreLibraryOrientation()
            let elapsed = Int(Date().timeIntervalSince(sessionStartDate))
            store.recordPlayDuration(elapsed, for: game)
            // [DSH-KEEPALIVE] a running session is kept alive; teardown happens in GameSessionKeeper.drop()
            if keepSessionForLater() {
                return
            }
            let releaseScope = stopScopeHandler
            stopScopeHandler = nil
            shinkiSession.stop {
                releaseScope?()
            }
        }
        .onChange(of: orientationPrefRaw) { _, _ in
            AppOrientationController.applyPlayerOrientation(orientationPreference)
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard usesLiveShinkiCore else { return }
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
            if usesLiveShinkiCore {
                shinkiSession.setPaused(showing)
            }
        }
        #if targetEnvironment(simulator)
        .onChange(of: shinkiSession.phase) { _, newPhase in
            if newPhase == .running && !hasScheduledSimScript {
                hasScheduledSimScript = true
                runSimulatorAutoScriptIfConfigured()
            }
            // [DSH-KEEPALIVE-TEST 20261209] exercise the keep -> adopt path without leaving the view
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
            // [DSH-SIM-LOOP] 自动 stop → 再 start，无人值守复现「第二次进不去」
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
        #endif
        // [Muse 2026-12-11] 游戏内干净退出（引擎 SESSION_FINISHED / 打开被取消 /
        // stop 完成，phase 变 .finished）直接返回游戏库主页，不再停在「游戏已结束」
        // 卡片等用户点按钮——这是 Yi 真机测试时明确的预期。异常仍走 .failed 卡片。
        // dismiss 后 onDisappear 里 phase 不是 .running，不会保活，会走 stop() 收尾，
        // 与原来点卡片按钮的路径一致。卡片保留作兜底。
        .onChange(of: shinkiSession.phase) { _, newPhase in
            guard newPhase == .finished else { return }
            #if targetEnvironment(simulator)
            // SIM-LOOP 测试的 stop() 也会把 phase 置 .finished，但那是要在同一
            // 页面自动重启，不能 dismiss，否则连续重进测试会被打断。
            if ProcessInfo.processInfo.environment["LILAS_SIM_REOPEN_LOOP"] != nil { return }
            #endif
            LaunchDiagnostics.log("[UI] session finished, returning to library")
            dismiss()
        }
        .onChange(of: shinkiSession.phase) { _, newPhase in
            guard newPhase == .running else { return }
            showStartupDiagnostics = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                showStartupDiagnostics = false
            }
        }
        // [DSH-AUTO-MODAL 20261208] 提示类弹窗自动确认：真机与模拟器都生效，受「设置 → 游戏体验」开关控制；
        // 模拟器另可用 LILAS_SIM_AUTO_MODAL=1 强制打开（调试用）。
        .onChange(of: shinkiSession.activeModal?.id) { _, _ in
            handleAutoModalIfNeeded()
        }
        .alert(
            shinkiSession.activeModal?.title ?? "游戏提示",
            isPresented: Binding(
                get: { shinkiSession.activeModal != nil },
                set: { isPresented in
                    if !isPresented, let first = shinkiSession.activeModal?.buttons.first {
                        shinkiSession.answerModal(buttonId: first.id)
                    }
                }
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
        .sheet(isPresented: $showInGameMenu) {
            inGameControlSheet
        }
        .sheet(isPresented: $showDiagnosticsLog) {
            LaunchDiagnosticsSheet()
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
                    Button("查看日志") {
                        showDiagnosticsLog = true
                    }
                    .buttonStyle(.bordered)
                    Button("返回游戏库") {
                        shinkiSession.stop()
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(24)
            .lilasGlassCard(cornerRadius: 26)
            .padding(.horizontal, 24)

        case .finished:
            // [Muse 2026-12-11] 干净退出零闪现：phase 变 .finished 的同一帧
            // overlay 先渲染、onChange 的 dismiss 后到，卡片会闪现一小会
            // （Yi 0.2.4 真机复测发现，游戏内退出可见、宿主按钮退出不闪）。
            // .finished 不再渲染卡片，直接等 onChange dismiss 回游戏库；
            // 仅 SIM-LOOP 测试（守卫不 dismiss、原地重启）保留卡片兜底。
            // 异常仍走 .failed 卡片，不受影响。
            // 原文卡片保留如下（SIM-LOOP 分支内仍是同一份）：
            // VStack(spacing: 14) {
            //     Text("游戏已结束") ...
            //     Button("返回游戏库") { dismiss() } ...
            // }
            // .padding(24).lilasGlassCard(cornerRadius: 24)
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.environment["LILAS_SIM_REOPEN_LOOP"] != nil {
                VStack(spacing: 14) {
                    Text("游戏已结束")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Button("返回游戏库") {
                        dismiss()
                    }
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

    /// [DSH-AUTO-MODAL 20261208] 命中「提示类」弹窗时自动点第一个按钮。
    /// 报错弹窗（caption 为 ios / Error，或正文含 exception / 失败）不会被自动确认。
    private func handleAutoModalIfNeeded() {
        guard let modal = shinkiSession.activeModal, let first = modal.buttons.first else { return }
        var enabled = autoConfirmInfoModal
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["LILAS_SIM_AUTO_MODAL"] == "1" { enabled = true }
        #endif
        guard enabled, modal.isInformational else { return }
        LaunchDiagnostics.log("[DSH-AUTO-MODAL] auto-confirm id=\(modal.id) title=\(modal.title) btn=\(first.label)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            shinkiSession.answerModal(buttonId: first.id)
        }
    }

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

            if !diagFeed.recentLines.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(diagFeed.recentLines.suffix(6).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 10, weight: .regular, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.84))
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(10)
                .frame(maxWidth: 320, alignment: .leading)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            HStack(spacing: 10) {
                ShareLink(item: LaunchDiagnostics.lastLaunchLogURL) {
                    Label("导出日志", systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(.white)

                Button(copiedDebugHint ? "已复制" : "复制日志") {
                    UIPasteboard.general.string = LaunchDiagnostics.readLastLaunchLog()
                    LilaSHaptics.light()
                    copiedDebugHint = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copiedDebugHint = false
                    }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .tint(.white)

                Button("返回") {
                    shinkiSession.stop()
                    dismiss()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(LilaSTheme.lilac)
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 22)
        .lilasGlassCard(cornerRadius: 26)
        .padding(.horizontal, 20)
    }

    // [DSH-SIM-LOOP 20261208] engine start helper (extracted so the auto loop can restart)
    private func startEngine(binaryURL: URL, rootURL: URL, size: CGSize, scale: CGFloat) {
        shinkiSession.start(
            gameTitle: game.title,
            engineId: game.engineId,
            frameworkName: bundledDescriptor?.frameworkName ?? game.engineId,
            binaryURL: binaryURL,
            gameRootURL: rootURL,
            drawableSize: size,
            scaleFactor: scale,
            encoding: game.encoding,
            customFontPath: store.resolvedFontPath(for: game)
        )
    }

    // [DSH-KEEPALIVE] identity of the session that may survive a return to the library
    // [DSH-KEEPALIVE] stable key: same game => same session may be resumed
    private var sessionKeepKey: String {
        // [Muse 2026-12-11] 原文："\(game.id)|\(game.title)"；原因：title 可改名，改名后 key 对不上、保活会话永远 adopt 不到；game.id 是稳定唯一键。LibraryView 的 peek key 已同步改。
        // "\(game.id)|\(game.title)"
        "\(game.id)"
    }

    private func adoptKeptSessionIfAvailable() {
        guard adoptedSession != nil else { return }
        // [Muse 2026-12-11] 原文：_ = GameSessionKeeper.shared.take(key: sessionKeepKey)
        // 原因：take() 返回的 Entry 里带有旧的 security-scoped releaseScope（上次退出时
        // keepSessionForLater() 把 stopScopeHandler 存进 keeper 的唯一句柄）；原代码用 _ 丢弃
        // 返回值，旧 scope 从此再也停不掉——而 onAppear 刚又为同一目录新取了一个 scope
        // （stopScopeHandler），于是每次重进同一原地导入游戏就漏一次 start/stop 配对。
        // 修法：取回旧 releaseScope 恢复为 stopScopeHandler，同时释放刚新取的多余 scope
        // （保活会话本来就跑在旧 scope 之下，两个 scope 指向同一目录，留旧的即可）。
        // 保守点：只有旧 Entry 真带 releaseScope 时才释放新 scope；若旧会话本就没有 scope
        // （如上次 onAppear 时 resolve 失败），保留新 scope 不动，避免会话进行中失访。
        // _ = GameSessionKeeper.shared.take(key: sessionKeepKey)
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
            // [Muse 2026-12-11] 注释：native_view 现状——当前所有已安装引擎实际都走 cpu_rgba8 的 MetalFrameCanvasView（见上：isInstalled 分支不看 renderMode，直接用 Metal 帧画布）；NativeMetalHostView 只出现在这里的“framework 未安装”占位分支，且未传 onSurfaceReady、无任何引擎接线；wgpu 系引擎（siglus_rs / ethornell_rs / rfvp）在 detector 里声明 native_view，但宿主侧尚未接线。本分支仅作注释，不改行为。
            case .nativeView:
                ZStack {
                    NativeMetalHostView()
                        .ignoresSafeArea()
                    stagePlaceholderOverlay(
                        badge: "Mode A · CAMetalLayer 直绘就绪",
                        note: "此包暂未内置 \(game.engineName) 引擎框架，等待对应 .framework 构建完成后即可直接运行。"
                    )
                }

            case .cpuRgba8:
                ZStack {
                    MetalFrameCanvasView()
                        .ignoresSafeArea()
                    stagePlaceholderOverlay(
                        badge: "Mode B · Metal 帧画布就绪",
                        note: "此包暂未内置 \(game.engineName) 引擎框架，等待对应 .framework 构建完成后即可直接运行。"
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

    /// `krkr2.framework` natively mounts `data.xp3` when no loose `startup.tjs` is present.
    /// If an earlier dev build wrote LilaSGal's auto-generated stub next to `data.xp3`,
    /// remove only our own stub so the engine boots `data.xp3` directly.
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
                    LabeledContent("渲染模式", value: usesLiveShinkiCore ? "Metal 实机渲染（节能自适应 60/15Hz）" : game.renderMode.label)
                    // [Muse 2026-12-11] 新增：渲染管线错误状态；原因：buildPipeline 失败时原来只静默黑屏，诊断里看不到；现在失败记到 LaunchDiagnostics 并在这里可见。
                    LabeledContent("渲染管线", value: metalRenderer?.lastPipelineError ?? "正常")
                    LabeledContent("文本编码", value: game.encoding.displayName)
                    Picker("屏幕方向", selection: $orientationPrefRaw) {
                        ForEach(PlayerOrientationPreference.allCases) { option in
                            Text(option.label).tag(option.rawValue)
                        }
                    }
                    Toggle("铺满全屏（裁切留边）", isOn: $aspectFillMode)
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
                        showInGameMenu = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            showDiagnosticsLog = true
                        }
                    } label: {
                        Label("查看 / 导出启动诊断日志", systemImage: "doc.text.magnifyingglass")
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

                Section("极简全屏手势说明") {
                    LabeledContent("单指轻点 / 滑动", value: "左键点击 / 推进剧情 / 拖拽")
                    LabeledContent("双指轻点", value: "右键菜单")
                    LabeledContent("双指上下滑", value: "鼠标滚轮 / 查看历史记录")
                    LabeledContent("三指轻点", value: "呼出本控制面板")
                }

                Section {
                    Button(role: .destructive) {
                        showInGameMenu = false
                        let releaseScope = stopScopeHandler
                        stopScopeHandler = nil
                        shinkiSession.stop {
                            releaseScope?()
                        }
                        dismiss()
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
