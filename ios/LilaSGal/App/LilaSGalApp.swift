import AVFoundation
import SwiftUI
import UIKit

enum PlayerOrientationPreference: String, CaseIterable, Identifiable {
    case landscape
    case system
    case portrait

    var id: String { rawValue }

    var label: String {
        switch self {
        case .landscape: return "横屏（默认）"
        case .system: return "跟随系统"
        case .portrait: return "竖屏"
        }
    }
}

@MainActor
enum AppOrientationController {
    static var supportedMask: UIInterfaceOrientationMask =
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait

    static var storedPlayerPreference: PlayerOrientationPreference {
        let raw = UserDefaults.standard.string(forKey: "lilas.player.orientation") ?? PlayerOrientationPreference.landscape.rawValue
        return PlayerOrientationPreference(rawValue: raw) ?? .landscape
    }

    static var preferredPresentationOrientation: UIInterfaceOrientation {
        switch storedPlayerPreference {
        case .landscape: return .landscapeRight
        case .portrait: return .portrait
        case .system: return .landscapeRight
        }
    }

    static func prepareMaskForPlayer(_ preference: PlayerOrientationPreference) {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        switch preference {
        case .landscape:
            supportedMask = .landscape
        case .system:
            supportedMask = isPad ? .all : .allButUpsideDown
        case .portrait:
            supportedMask = .portrait
        }
        notifySupportedOrientationsChanged()
    }

    static func applyPlayerOrientation(_ preference: PlayerOrientationPreference) {
        prepareMaskForPlayer(preference)
        switch preference {
        case .landscape:
            requestSceneOrientation(.landscapeRight, onlyIfNotMatching: { $0.isLandscape })
        case .system:
            break
        case .portrait:
            requestSceneOrientation(.portrait, onlyIfNotMatching: { $0.isPortrait })
        }
    }

    static func restoreLibraryOrientation() {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        supportedMask = isPad ? .all : .portrait
        notifySupportedOrientationsChanged()
        if !isPad {
            requestSceneOrientation(.portrait, onlyIfNotMatching: { $0.isPortrait })
        }
    }

    private static func notifySupportedOrientationsChanged() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                var vc = window.rootViewController
                while let current = vc {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    vc = current.presentedViewController
                }
            }
        }
    }

    private static func requestSceneOrientation(
        _ target: UIInterfaceOrientationMask,
        onlyIfNotMatching alreadyMatches: (UIInterfaceOrientation) -> Bool
    ) {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            if alreadyMatches(windowScene.interfaceOrientation) {
                continue
            }
            let prefs = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: target)
            windowScene.requestGeometryUpdate(prefs) { error in
                LaunchDiagnostics.log("[UI] orientation request deferred: \(error.localizedDescription)")
            }
        }
    }
}

/// Top-level `UIHostingController` subclass used to present the full-screen game player so UIKit
/// reads `supportedInterfaceOrientations` and `preferredInterfaceOrientationForPresentation`
/// directly from the presented controller itself (fixing intermittent portrait-lock races in
/// LiveContainer / SwiftUI `.fullScreenCover`).
final class OrientationLockedHostingController<Content: View>: UIHostingController<Content> {
    var onDismissed: (() -> Void)?

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        AppOrientationController.supportedMask
    }

    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        AppOrientationController.preferredPresentationOrientation
    }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    // [Codex 2026-12-13] 原 Probe + 160/180/450ms 重试会在菜单关闭后重锁横屏。
    // 全屏宿主在显示完成时接管方向，退出后由宿主统一还原。
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !isBeingDismissed else { return }
        AppOrientationController.applyPlayerOrientation(AppOrientationController.storedPlayerPreference)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            onDismissed?()
        }
    }
}

private struct OrientationLockedCoverPresenter<Item: Identifiable, Content: View>: UIViewControllerRepresentable {
    @Binding var item: Item?
    @Environment(\.appLanguage) private var appLanguage
    let content: (Item) -> Content

    final class Coordinator {
        var presentedItemID: AnyHashable?
        weak var presentedController: UIViewController?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController {
        let vc = UIViewController()
        vc.view.backgroundColor = .clear
        vc.view.isUserInteractionEnabled = false
        return vc
    }

    func updateUIViewController(_ hostVC: UIViewController, context: Context) {
        let coord = context.coordinator
        if let activeItem = item {
            let newID = AnyHashable(activeItem.id)
            // [Codex 2026-12-14] 退出时 recordPlayDuration 会刷新首页。绑定清空前即使 weak 宿主
            // 已释放也不能再次 present 同一游戏，否则退出后会重开引擎并再次请求横屏。
            if coord.presentedItemID == newID {
                return
            }
            let itemBinding = $item
            let lang = appLanguage
            let rootedContent = content(activeItem)
                .environment(\.appLanguage, lang)
                .environment(\.locale, lang.locale)
            let hosting = OrientationLockedHostingController(rootView: rootedContent)
            hosting.modalPresentationStyle = .fullScreen
            hosting.view.backgroundColor = .black
            hosting.onDismissed = { [weak coord, weak hosting] in
                // 外部关闭时同步绑定，旧播放器不能清空下一次启动。
                guard let coord, let hosting, coord.presentedController === hosting else { return }
                coord.presentedController = nil
                if itemBinding.wrappedValue?.id == activeItem.id {
                    itemBinding.wrappedValue = nil
                }
                coord.presentedItemID = nil
                AppOrientationController.restoreLibraryOrientation()
            }

            coord.presentedItemID = newID
            coord.presentedController = hosting

            let presentBlock = {
                guard coord.presentedController === hosting else { return }
                var presenter: UIViewController = hostVC
                while let next = presenter.presentedViewController, !next.isBeingDismissed {
                    presenter = next
                }
                AppOrientationController.prepareMaskForPlayer(AppOrientationController.storedPlayerPreference)
                presenter.present(hosting, animated: false)
            }
            if hostVC.view.window != nil {
                DispatchQueue.main.async(execute: presentBlock)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: presentBlock)
            }
        } else {
            coord.presentedItemID = nil
            guard let presented = coord.presentedController else { return }
            coord.presentedController = nil
            if !presented.isBeingDismissed {
                presented.dismiss(animated: false) {
                    guard coord.presentedItemID == nil else { return }
                    AppOrientationController.restoreLibraryOrientation()
                }
            }
        }
    }
}

extension View {
    func orientationLockedFullScreenCover<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        background(
            OrientationLockedCoverPresenter(item: item, content: content)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        )
    }
}

final class LilaSAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        AppOrientationController.supportedMask
    }
}

private struct AriaSRootView: View {
    @ObservedObject var store: GameLibraryStore
    @AppStorage("lilas.appearanceMode") private var appearanceRaw: String = AppearanceMode.system.rawValue
    @AppStorage(AppLanguage.preferenceKey) private var appLanguageRaw: String = AppLanguage.system.rawValue
    @State private var showBrandIntro: Bool = {
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.environment["LILAS_SIM_AUTO_GAME"] == nil
            && ProcessInfo.processInfo.environment["LILAS_SIM_ENGINE_SELFTEST"] == nil
            && ProcessInfo.processInfo.environment["LILAS_SIM_PREVIEW_SKIN"] == nil
        #else
        return true
        #endif
    }()

    private var appearanceMode: AppearanceMode {
        AppearanceMode(rawValue: appearanceRaw) ?? .system
    }

    private var appLanguage: AppLanguage {
        AppLanguage(rawValue: appLanguageRaw) ?? .system
    }

    private var activeIntroSkin: BrandIntroSkin {
        BrandIntroSkin.forAppearance(appearanceMode)
    }

    var body: some View {
        ZStack {
            LibraryView(store: store)
            if showBrandIntro {
                LilaSBrandIntroView(skin: activeIntroSkin) {
                    // [小染 20261216] Intentionally do NOT set showBrandIntro = false here.
                    // The intro stage hides its own UIKit view after the fade; keeping the overlay
                    // mounted means the root ZStack over the Liquid Glass / blur LibraryView is
                    // never re-evaluated at the handoff, eliminating the last possible real-device
                    // 1-frame flash source (removing the overlay from the SwiftUI tree).
                }
                .zIndex(999)
            }
        }
        .tint(LilaSTheme.lilac)
        .preferredColorScheme(appearanceMode.colorScheme)
        .environment(\.appLanguage, appLanguage)
        .environment(\.locale, appLanguage.locale)
    }
}

@main
struct LilaSGalApp: App {
    @UIApplicationDelegateAdaptor(LilaSAppDelegate.self) private var appDelegate
    @StateObject private var store = GameLibraryStore()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        LaunchDiagnostics.installCrashHandlersIfNeeded()
        let savedAppearance = UserDefaults.standard.string(forKey: "lilas.appearanceMode")
            .flatMap(AppearanceMode.init(rawValue:)) ?? .system
        BrandIntroAssetCache.shared.prewarm(skin: BrandIntroSkin.forAppearance(savedAppearance))
        configureAudioSession()
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            GameSessionKeeper.shared.drop()
        }
    }

    var body: some Scene {
        WindowGroup {
            AriaSRootView(store: store)
                .task {
                    #if targetEnvironment(simulator)
                    if ProcessInfo.processInfo.environment["LILAS_SIM_ENGINE_SELFTEST"] == "1" {
                        ShinkiEngineSession.runBundledEngineSelfTest()
                    }
                    if ProcessInfo.processInfo.environment["LILAS_SIM_RESCAN"] == "1" {
                        store.refreshManagedDocumentsGames()
                        LaunchDiagnostics.log("[DSH-SIM-RESCAN] forced library rescan")
                    }
                    if let rawSkin = ProcessInfo.processInfo.environment["LILAS_SIM_PREVIEW_SKIN"],
                       let skin = BrandIntroSkin(rawValue: rawSkin) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                            BrandIntroPreviewPresenter.present(skin: skin)
                        }
                    }
                    #endif
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .background {
                        GameSessionKeeper.shared.drop()
                    }
                }
        }
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
    }
}
