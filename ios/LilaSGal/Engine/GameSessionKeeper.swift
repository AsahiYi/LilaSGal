import Foundation

/// [DSH-KEEPALIVE 20261209] 返回游戏库后把跑着的引擎会话保留在进程里。
///
/// 背景：krkr2 的脚本层不支持「同一进程里第二次 open()」——第二次跑 `startup.tjs` 会在
/// `override.tjs → KAGWindow_createMyMenus` 处访问 null 对象（详见 `docs/DSH-CHANGELOG.md` D16）。
/// 因此这里采取「保活」策略：退出到游戏库时只暂停、不销毁；再次进入同一游戏直接复用同一个会话，
/// 完全不触发第二次初始化。只有切换到别的游戏、或 App 进入后台被杀时，才真正 stop。
///
/// [Muse 2026-12-11] 本类加 NSLock 保护 current/currentKey；原因：原先无锁、无 @MainActor，keep/peek/take/drop 多线程读写会竞态。
/// 没用 @MainActor：无法在 Linux 上验证所有调用点的 actor 隔离，且 NSLock 对现有调用点零侵入；所有调用点目前都在主线程
/// （PlayerContainerView / LibraryView / LilaSGalApp），锁只是防御。stop() 在锁内调用是安全的——它只把 close 排进 engineQueue，不会同步回调 keeper。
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

    private let lock = NSLock()
    private var current: Entry?
    private var currentKey: String?

    var hasLiveSession: Bool {
        lock.lock()
        defer { lock.unlock() }
        return current != nil
    }

    func keep(session: ShinkiEngineSession, key: String, releaseScope: (() -> Void)?) {
        lock.lock()
        defer { lock.unlock() }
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
        lock.lock()
        defer { lock.unlock() }
        guard currentKey == key else { return nil }
        return current?.session
    }

    func take(key: String) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        guard currentKey == key, let entry = current else { return nil }
        current = nil
        currentKey = nil
        LaunchDiagnostics.log("[DSH-KEEPALIVE] resume session key=\(key)")
        return entry
    }

    func drop() {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = current else { return }
        current = nil
        currentKey = nil
        entry.session.stop { entry.releaseScope?() }
    }
}
