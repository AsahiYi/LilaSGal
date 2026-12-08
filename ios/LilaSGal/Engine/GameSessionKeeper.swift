import Foundation

/// [DSH-KEEPALIVE 20261209] 返回游戏库后把跑着的引擎会话保留在进程里。
///
/// 背景：krkr2 的脚本层不支持「同一进程里第二次 open()」——第二次跑 `startup.tjs` 会在
/// `override.tjs → KAGWindow_createMyMenus` 处访问 null 对象（详见 `docs/DSH-CHANGELOG.md` D16）。
/// 因此这里采取「保活」策略：退出到游戏库时只暂停、不销毁；再次进入同一游戏直接复用同一个会话，
/// 完全不触发第二次初始化。只有切换到别的游戏、或 App 进入后台被杀时，才真正 stop。
final class GameSessionKeeper {
    static let shared = GameSessionKeeper()

    final class Entry {
        let session: ShinkiEngineSession
        let releaseScope: (() -> Void)?
        init(session: ShinkiEngineSession, releaseScope: (() -> Void)?) {
            self.session = session
            self.releaseScope = releaseScope
        }
    }

    private var current: Entry?
    private var currentKey: String?

    var hasLiveSession: Bool { current != nil }

    func keep(session: ShinkiEngineSession, key: String, releaseScope: (() -> Void)?) {
        // 已有别的会话被保活时先彻底收掉，避免同时跑两个引擎。
        if let old = current, old.session !== session {
            old.session.stop { old.releaseScope?() }
        }
        current = Entry(session: session, releaseScope: releaseScope)
        currentKey = key
        LaunchDiagnostics.log("[DSH-KEEPALIVE] keep session key=\(key)")
    }

    /// [DSH-KEEPALIVE] read-only lookup used when the player view is constructed
    func peek(key: String) -> ShinkiEngineSession? {
        guard currentKey == key else { return nil }
        return current?.session
    }

    func take(key: String) -> Entry? {
        guard currentKey == key, let entry = current else { return nil }
        current = nil
        currentKey = nil
        LaunchDiagnostics.log("[DSH-KEEPALIVE] resume session key=\(key)")
        return entry
    }

    func drop() {
        guard let entry = current else { return }
        current = nil
        currentKey = nil
        entry.session.stop { entry.releaseScope?() }
    }
}
