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

/// Full-screen minimalist gesture overlay:
/// - 1-finger tap: advance / primary click
/// - 2-finger tap: right-click (game menu)
/// - 2-finger vertical drag: mouse wheel (backlog)
/// - 3-finger tap: open LilaSGal in-game control menu
struct MinimalGestureCaptureView: UIViewRepresentable {
    var onPrimaryTap: (CGPoint) -> Void
    var onSecondaryTap: (CGPoint) -> Void
    var onWheelDelta: (CGFloat) -> Void
    var onOpenMenu: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onPrimaryTap: onPrimaryTap,
            onSecondaryTap: onSecondaryTap,
            onWheelDelta: onWheelDelta,
            onOpenMenu: onOpenMenu
        )
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true

        let tap1 = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap1(_:)))
        tap1.numberOfTouchesRequired = 1

        let tap2 = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap2(_:)))
        tap2.numberOfTouchesRequired = 2

        let tap3 = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap3(_:)))
        tap3.numberOfTouchesRequired = 3

        let pan2 = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan2(_:)))
        pan2.minimumNumberOfTouches = 2
        pan2.maximumNumberOfTouches = 2

        tap1.require(toFail: tap2)
        tap2.require(toFail: tap3)

        view.addGestureRecognizer(tap1)
        view.addGestureRecognizer(tap2)
        view.addGestureRecognizer(tap3)
        view.addGestureRecognizer(pan2)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}

    final class Coordinator: NSObject {
        let onPrimaryTap: (CGPoint) -> Void
        let onSecondaryTap: (CGPoint) -> Void
        let onWheelDelta: (CGFloat) -> Void
        let onOpenMenu: () -> Void
        private var lastPanY: CGFloat = 0

        init(
            onPrimaryTap: @escaping (CGPoint) -> Void,
            onSecondaryTap: @escaping (CGPoint) -> Void,
            onWheelDelta: @escaping (CGFloat) -> Void,
            onOpenMenu: @escaping () -> Void
        ) {
            self.onPrimaryTap = onPrimaryTap
            self.onSecondaryTap = onSecondaryTap
            self.onWheelDelta = onWheelDelta
            self.onOpenMenu = onOpenMenu
        }

        @objc func handleTap1(_ g: UITapGestureRecognizer) {
            onPrimaryTap(g.location(in: g.view))
        }

        @objc func handleTap2(_ g: UITapGestureRecognizer) {
            onSecondaryTap(g.location(in: g.view))
        }

        @objc func handleTap3(_ g: UITapGestureRecognizer) {
            onOpenMenu()
        }

        @objc func handlePan2(_ g: UIPanGestureRecognizer) {
            let y = g.translation(in: g.view).y
            if g.state == .began {
                lastPanY = y
            } else if g.state == .changed {
                let dy = y - lastPanY
                if abs(dy) >= 18 {
                    onWheelDelta(dy)
                    lastPanY = y
                }
            }
        }
    }
}

struct PlayerContainerView: View {
    let game: GameItem
    @ObservedObject var store: GameLibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var showInGameMenu = false
    @State private var resolvedRootURL: URL?
    @State private var stopScopeHandler: (() -> Void)?
    @State private var lastGestureHint: String = "三指轻点呼出菜单"

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let rootURL = resolvedRootURL {
                playerSurface(rootURL: rootURL)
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

            // For Mode A / B, capture full-screen minimalist gestures on top of canvas
            if game.renderMode != .webview {
                MinimalGestureCaptureView(
                    onPrimaryTap: { pt in
                        lastGestureHint = "左键推进 (\(Int(pt.x)), \(Int(pt.y)))"
                    },
                    onSecondaryTap: { _ in
                        lastGestureHint = "右键菜单"
                    },
                    onWheelDelta: { dy in
                        lastGestureHint = dy > 0 ? "滚轮向上（历史记录）" : "滚轮向下"
                    },
                    onOpenMenu: {
                        showInGameMenu = true
                    }
                )
                .ignoresSafeArea()
            }

            // Discreet Liquid Glass corner trigger fallback (always reachable even in WebView mode)
            VStack {
                HStack {
                    Spacer()
                    Button {
                        LilaSHaptics.light()
                        showInGameMenu = true
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .lilasGlassCapsule(tint: nil, interactive: true)
                    }
                    .buttonStyle(ScalePressButtonStyle(pressedScale: 0.90))
                    .padding(14)
                }
                Spacer()
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            store.markPlayed(game)
            if let resolved = store.resolveGameURL(for: game) {
                resolvedRootURL = resolved.url
                stopScopeHandler = resolved.stopScope
            }
        }
        .onDisappear {
            stopScopeHandler?()
            stopScopeHandler = nil
        }
        .sheet(isPresented: $showInGameMenu) {
            inGameControlSheet
        }
    }

    @ViewBuilder
    private func playerSurface(rootURL: URL) -> some View {
        switch game.renderMode {
        case .webview:
            let entry = game.entryFile.isEmpty ? "index.html" : game.entryFile
            TyranoWebPlayerView(
                entryURL: rootURL.appendingPathComponent(entry),
                readAccessRoot: rootURL
            )
            .ignoresSafeArea()

        case .nativeView:
            ZStack {
                NativeMetalHostView()
                    .ignoresSafeArea()
                stagePlaceholderOverlay(
                    badge: "Mode A · CAMetalLayer 直绘就绪",
                    note: "阶段 1 接入 \(game.engineName) Framework 后将直接在此视图输出游戏画面与音频。"
                )
            }

        case .cpuRgba8:
            ZStack {
                MetalFrameCanvasView()
                    .ignoresSafeArea()
                stagePlaceholderOverlay(
                    badge: "Mode B · Metal 帧画布就绪",
                    note: "阶段 1/2 接入 \(game.engineName) Framework 后将通过 Metal 纹理管线实时绘制。"
                )
            }

        case .unknown:
            stagePlaceholderOverlay(
                badge: "未识别引擎",
                note: "当前目录未匹配到已知引擎文件头，请确认已选择游戏根目录。"
            )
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
                    LabeledContent("游戏", value: game.title)
                    LabeledContent("识别引擎", value: game.engineName)
                    LabeledContent("渲染模式", value: game.renderMode.label)
                    LabeledContent("文本编码", value: game.encoding.displayName)
                }

                Section("快捷操作") {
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
                    LabeledContent("单指轻点", value: "推进剧情 / 左键点击")
                    LabeledContent("双指轻点", value: "右键菜单")
                    LabeledContent("双指上下滑", value: "鼠标滚轮 / 查看历史记录")
                    LabeledContent("三指轻点", value: "呼出本控制面板")
                }

                Section {
                    Button(role: .destructive) {
                        showInGameMenu = false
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
