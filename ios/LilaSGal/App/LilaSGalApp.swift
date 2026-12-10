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

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let pref = AppOrientationController.storedPlayerPreference
        AppOrientationController.prepareMaskForPlayer(pref)
        setNeedsUpdateOfSupportedInterfaceOrientations()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let pref = AppOrientationController.storedPlayerPreference
        AppOrientationController.applyPlayerOrientation(pref)
        setNeedsUpdateOfSupportedInterfaceOrientations()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard let self, self.view.window != nil else { return }
            AppOrientationController.applyPlayerOrientation(AppOrientationController.storedPlayerPreference)
            self.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            AppOrientationController.restoreLibraryOrientation()
            onDismissed?()
        }
    }
}

private struct OrientationLockedCoverPresenter<Item: Identifiable, Content: View>: UIViewControllerRepresentable {
    @Binding var item: Item?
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
            if coord.presentedItemID == newID, coord.presentedController != nil {
                return
            }
            let pref = AppOrientationController.storedPlayerPreference
            AppOrientationController.prepareMaskForPlayer(pref)

            let itemBinding = $item
            let hosting = OrientationLockedHostingController(rootView: content(activeItem))
            hosting.modalPresentationStyle = .fullScreen
            hosting.view.backgroundColor = .black
            hosting.onDismissed = { [weak coord] in
                DispatchQueue.main.async {
                    coord?.presentedItemID = nil
                    coord?.presentedController = nil
                    if itemBinding.wrappedValue != nil {
                        itemBinding.wrappedValue = nil
                    }
                }
            }

            coord.presentedItemID = newID
            coord.presentedController = hosting

            let presentBlock = {
                guard coord.presentedController === hosting else { return }
                var presenter: UIViewController = hostVC
                while let next = presenter.presentedViewController, !next.isBeingDismissed {
                    presenter = next
                }
                AppOrientationController.prepareMaskForPlayer(pref)
                presenter.present(hosting, animated: false) {
                    AppOrientationController.applyPlayerOrientation(pref)
                    hosting.setNeedsUpdateOfSupportedInterfaceOrientations()
                }
            }
            if hostVC.view.window != nil {
                DispatchQueue.main.async(execute: presentBlock)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: presentBlock)
            }
        } else if let presented = coord.presentedController {
            coord.presentedItemID = nil
            coord.presentedController = nil
            if !presented.isBeingDismissed {
                presented.dismiss(animated: false) {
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

/// Invisible UIKit lifecycle bridge embedded inside `PlayerContainerView` so orientation updates
/// fire strictly AFTER `.fullScreenCover`'s modal presentation transition finishes (`viewDidAppear`),
/// preventing iOS from silently dropping `requestGeometryUpdate` during presentation animation.
struct OrientationLifecycleHost: UIViewControllerRepresentable {
    let preference: PlayerOrientationPreference

    final class ProbeViewController: UIViewController {
        var preference: PlayerOrientationPreference = .landscape

        override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
            AppOrientationController.supportedMask
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            applyNowAndRetry()
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            parent?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }

        func applyNowAndRetry() {
            let pref = preference
            AppOrientationController.applyPlayerOrientation(pref)
            parent?.setNeedsUpdateOfSupportedInterfaceOrientations()
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(180))
                guard let self, self.view.window != nil else { return }
                AppOrientationController.applyPlayerOrientation(self.preference)
                try? await Task.sleep(for: .milliseconds(270))
                guard self.view.window != nil else { return }
                AppOrientationController.applyPlayerOrientation(self.preference)
            }
        }
    }

    func makeUIViewController(context: Context) -> ProbeViewController {
        let vc = ProbeViewController()
        vc.preference = preference
        vc.view.backgroundColor = .clear
        vc.view.isUserInteractionEnabled = false
        return vc
    }

    func updateUIViewController(_ uiViewController: ProbeViewController, context: Context) {
        if uiViewController.preference != preference {
            uiViewController.preference = preference
            if uiViewController.view.window != nil {
                uiViewController.applyNowAndRetry()
            }
        }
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

@main
struct LilaSGalApp: App {
    @UIApplicationDelegateAdaptor(LilaSAppDelegate.self) private var appDelegate
    @StateObject private var store = GameLibraryStore()
    // [Muse 2026-12-11] 新增：监听 scenePhase；原因：App 进后台时要释放 GameSessionKeeper 保活的会话，否则引擎常驻内存。
    @Environment(\.scenePhase) private var scenePhase

    init() {
        LaunchDiagnostics.installCrashHandlersIfNeeded()
        configureAudioSession()
        // [Muse 2026-12-11] 新增：内存警告时释放保活会话；原因：保活会话占着引擎内存，收到警告先放它。注意取舍：drop() 只影响 keeper 里保活的会话，正在玩的会话不在 keeper 里，不会被误杀；唯一窄窗口是 LibraryView peek 后、PlayerContainerView onAppear take 前进后台/内存警告，会误杀一次将 adopt 的会话（玩家会看到“游戏已结束”，重进即可），已接受。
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
            RootTabView(store: store)
                .task {
                    // [DSH-SIM-RESCAN 20261209] test hook: force a library rescan so a freshly
                    // copied game folder becomes visible without any UI interaction.
                    // [DSH-ENGINE-SELFTEST] prove every bundled engine loads and exports the ABI
                    if ProcessInfo.processInfo.environment["LILAS_SIM_ENGINE_SELFTEST"] == "1" {
                        ShinkiEngineSession.runBundledEngineSelfTest()
                    }
                    if ProcessInfo.processInfo.environment["LILAS_SIM_RESCAN"] == "1" {
                        store.refreshManagedDocumentsGames()
                        LaunchDiagnostics.log("[DSH-SIM-RESCAN] forced library rescan")
                    }
                }
                // [Muse 2026-12-11] 新增：App 真正进后台时释放保活会话；原因：同内存警告注释；keeper 为空时 drop() 是空操作，正在玩的会话不受影响。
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
