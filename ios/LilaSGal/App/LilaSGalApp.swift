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

    static func applyPlayerOrientation(_ preference: PlayerOrientationPreference) {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        switch preference {
        case .landscape:
            supportedMask = .landscape
            notifySupportedOrientationsChanged()
            requestSceneOrientation(.landscapeRight, onlyIfNotMatching: { $0.isLandscape })
        case .system:
            supportedMask = isPad ? .all : .allButUpsideDown
            notifySupportedOrientationsChanged()
        case .portrait:
            supportedMask = .portrait
            notifySupportedOrientationsChanged()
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
            windowScene.requestGeometryUpdate(prefs) { _ in }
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

    init() {
        LaunchDiagnostics.installCrashHandlersIfNeeded()
        configureAudioSession()
    }

    var body: some Scene {
        WindowGroup {
            RootTabView(store: store)
        }
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
    }
}
