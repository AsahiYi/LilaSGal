import Darwin
import Foundation
import UIKit

/// Persistent, flush-on-write launch breadcrumb & POSIX signal crash recorder.
/// Stored under `Documents/Logs/last_launch.log` so users can inspect or copy it
/// both inside `设置 -> 诊断日志` and directly via iOS 「文件 -> LilaSGal -> Logs」.
enum LaunchDiagnostics {
    private static let lock = NSLock()
    private static var handlersInstalled = false
    private static var cLogPathBuffer: UnsafeMutablePointer<CChar>? = nil
    private static var cCrashFlagPathBuffer: UnsafeMutablePointer<CChar>? = nil

    static var logsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var lastLaunchLogURL: URL {
        logsDirectory.appendingPathComponent("last_launch.log")
    }

    private static var crashMarkerURL: URL {
        logsDirectory.appendingPathComponent(".last_crash_marker")
    }

    static func installCrashHandlersIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        guard !handlersInstalled else { return }
        handlersInstalled = true

        _ = logsDirectory
        cLogPathBuffer = strdup(lastLaunchLogURL.path)
        cCrashFlagPathBuffer = strdup(crashMarkerURL.path)

        NSSetUncaughtExceptionHandler { exception in
            let reason = exception.reason ?? "(no reason)"
            let stack = exception.callStackSymbols.prefix(20).joined(separator: "\n  ")
            LaunchDiagnostics.log("[CRASH][NSException] \(exception.name.rawValue): \(reason)\n  \(stack)")
            LaunchDiagnostics.writeCrashMarkerFileSync(label: "NSException: \(exception.name.rawValue)")
        }

        let signals: [Int32] = [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE]
        for sig in signals {
            var action = sigaction()
            action.__sigaction_u.__sa_handler = lilasSignalCrashHandler
            action.sa_mask = 0
            action.sa_flags = SA_RESETHAND
            sigaction(sig, &action, nil)
        }
    }

    static func beginLaunchSession(gameTitle: String, engineId: String, frameworkName: String, gamePath: String) {
        installCrashHandlersIfNeeded()
        clearCrashMarker()

        let header = """
        === LilaSGal Engine Launch Diagnostics ===
        Time: \(ISO8601DateFormatter().string(from: Date()))
        Device: \(UIDevice.current.model) | iOS \(UIDevice.current.systemVersion)
        AppBundle: \(Bundle.main.bundlePath)
        FrameworksDir: \(Bundle.main.privateFrameworksURL?.path ?? "(nil)")
        GameTitle: \(gameTitle)
        EngineId: \(engineId) | Framework: \(frameworkName)
        GamePath: \(gamePath)
        ------------------------------------------
        """

        lock.lock()
        defer { lock.unlock() }
        try? header.appending("\n").write(to: lastLaunchLogURL, atomically: true, encoding: .utf8)
    }

    static func log(_ message: String) {
        let ts = String(format: "%.3f", ProcessInfo.processInfo.systemUptime)
        let line = "[\(ts)] \(message)\n"

        lock.lock()
        defer { lock.unlock() }

        let path = lastLaunchLogURL.path
        let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_APPEND, mode_t(0o644))
        guard fd >= 0 else { return }
        line.withCString { ptr in
            let len = strlen(ptr)
            if len > 0 {
                _ = Darwin.write(fd, ptr, len)
            }
        }
        Darwin.fsync(fd)
        Darwin.close(fd)
    }

    static func readLastLaunchLog() -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let text = try? String(contentsOf: lastLaunchLogURL, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "暂无启动诊断记录。点击启动任意游戏后，系统会自动记录完整加载步骤与引擎输出。"
        }
        return text
    }

    static func clearLog() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: lastLaunchLogURL)
        try? FileManager.default.removeItem(at: crashMarkerURL)
    }

    static func consumePreviousCrashSummary() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let text = try? String(contentsOf: crashMarkerURL, encoding: .utf8) else {
            return nil
        }
        try? FileManager.default.removeItem(at: crashMarkerURL)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "上次引擎启动异常中断" : trimmed
    }

    private static func clearCrashMarker() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: crashMarkerURL)
    }

    private static func writeCrashMarkerFileSync(label: String) {
        guard let pathPtr = cCrashFlagPathBuffer else { return }
        let fd = Darwin.open(pathPtr, O_WRONLY | O_CREAT | O_TRUNC, mode_t(0o644))
        guard fd >= 0 else { return }
        label.withCString { ptr in
            _ = Darwin.write(fd, ptr, strlen(ptr))
        }
        Darwin.fsync(fd)
        Darwin.close(fd)
    }

    /// Async-signal-safe file append for fatal POSIX signals.
    fileprivate static func appendSignalMarkerAsyncSafe(_ sig: Int32) {
        let msg: StaticString
        switch sig {
        case SIGSEGV: msg = "[CRASH][POSIX] Fatal signal SIGSEGV (segmentation fault / stack overflow)\n"
        case SIGABRT: msg = "[CRASH][POSIX] Fatal signal SIGABRT (abort / uncaught C++ exception)\n"
        case SIGBUS:  msg = "[CRASH][POSIX] Fatal signal SIGBUS (bus error / invalid memory mapping)\n"
        case SIGILL:  msg = "[CRASH][POSIX] Fatal signal SIGILL (illegal instruction)\n"
        case SIGTRAP: msg = "[CRASH][POSIX] Fatal signal SIGTRAP (trap / Swift fatalError)\n"
        case SIGFPE:  msg = "[CRASH][POSIX] Fatal signal SIGFPE (arithmetic exception)\n"
        default:      msg = "[CRASH][POSIX] Fatal signal received\n"
        }

        if let logPath = cLogPathBuffer {
            let fd = Darwin.open(logPath, O_WRONLY | O_CREAT | O_APPEND, mode_t(0o644))
            if fd >= 0 {
                _ = Darwin.write(fd, msg.utf8Start, msg.utf8CodeUnitCount)
                Darwin.fsync(fd)
                Darwin.close(fd)
            }
        }
        if let flagPath = cCrashFlagPathBuffer {
            let fd = Darwin.open(flagPath, O_WRONLY | O_CREAT | O_TRUNC, mode_t(0o644))
            if fd >= 0 {
                _ = Darwin.write(fd, msg.utf8Start, msg.utf8CodeUnitCount)
                Darwin.fsync(fd)
                Darwin.close(fd)
            }
        }
    }
}

private func lilasSignalCrashHandler(_ sig: Int32) {
    LaunchDiagnostics.appendSignalMarkerAsyncSafe(sig)
    Darwin.raise(sig)
}
