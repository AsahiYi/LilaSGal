import Darwin
import Foundation
import SwiftUI
import UIKit

/// Live-observable, flush-on-write launch breadcrumb & one-shot POSIX crash backtrace logger.
/// Stored under `Documents/Logs/last_launch.log` and capped on read so UI never freezes.
final class LaunchDiagnosticsFeed: ObservableObject {
    static let shared = LaunchDiagnosticsFeed()
    @Published var recentLines: [String] = []

    func reset() {
        DispatchQueue.main.async {
            self.recentLines = []
        }
    }

    func append(_ line: String) {
        DispatchQueue.main.async {
            self.recentLines.append(line)
            if self.recentLines.count > 80 {
                self.recentLines.removeFirst(self.recentLines.count - 80)
            }
        }
    }
}

enum LaunchDiagnostics {
    private static let lock = NSLock()
    private static var handlersInstalled = false
    private static var cLogPathBuffer: UnsafeMutablePointer<CChar>? = nil
    private static var cCrashFlagPathBuffer: UnsafeMutablePointer<CChar>? = nil
    private static var backtraceBuffer: UnsafeMutablePointer<UnsafeMutableRawPointer?>? = nil
    private static let backtraceCapacity: Int32 = 32
    fileprivate static var fatalSignalHandled: Int32 = 0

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
        // Auto-trim any oversized legacy log file (e.g. from an earlier signal loop) so UI stays instant.
        trimOversizedLogIfNeededLocked()

        cLogPathBuffer = strdup(lastLaunchLogURL.path)
        cCrashFlagPathBuffer = strdup(crashMarkerURL.path)
        let btBuf = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: Int(backtraceCapacity))
        btBuf.initialize(repeating: nil, count: Int(backtraceCapacity))
        backtraceBuffer = btBuf

        NSSetUncaughtExceptionHandler { exception in
            let reason = exception.reason ?? "(no reason)"
            let stack = exception.callStackSymbols.prefix(24).joined(separator: "\n  ")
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

        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            let mb = LaunchDiagnostics.currentMemoryFootprintMB()
            LaunchDiagnostics.log(String(format: "[WARN][MEM] iOS MemoryWarning received! physFootprint=%.1f MB", mb))
        }
    }

    static func currentMemoryFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let kr: kern_return_t = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return -1.0 }
        return Double(info.phys_footprint) / (1024.0 * 1024.0)
    }

    static func beginLaunchSession(gameTitle: String, engineId: String, frameworkName: String, gamePath: String) {
        installCrashHandlersIfNeeded()
        clearCrashMarker()
        LaunchDiagnosticsFeed.shared.reset()

        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let appBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let entriesSummary = summarizeGameDirectory(atPath: gamePath)
        let header = """
        === LilaSGal Engine Launch Diagnostics ===
        AppVersion: \(appVersion) (\(appBuild))
        Time: \(ISO8601DateFormatter().string(from: Date()))
        Device: \(UIDevice.current.model) | iOS \(UIDevice.current.systemVersion)
        AppBundle: \(Bundle.main.bundlePath)
        FrameworksDir: \(Bundle.main.privateFrameworksURL?.path ?? "(nil)")
        GameTitle: \(gameTitle)
        EngineId: \(engineId) | Framework: \(frameworkName)
        GamePath: \(gamePath)
        GameEntries: \(entriesSummary)
        ------------------------------------------
        """

        lock.lock()
        let prevTail = readPreviousTailLocked(maxTailBytes: 4096, maxLines: 18)
        var initialContent = header + "\n"
        if !prevTail.isEmpty {
            initialContent += "--- Previous Session Tail ---\n"
            initialContent += prevTail + "\n"
            initialContent += "--- Current Session ---\n"
        }
        try? initialContent.write(to: lastLaunchLogURL, atomically: true, encoding: .utf8)
        lock.unlock()

        LaunchDiagnosticsFeed.shared.append("目标目录：\(URL(fileURLWithPath: gamePath).lastPathComponent)")
        LaunchDiagnosticsFeed.shared.append("目录文件：\(entriesSummary)")
    }

    static func log(_ message: String) {
        let ts = String(format: "%.3f", ProcessInfo.processInfo.systemUptime)
        let formatted = "[\(ts)] \(message)"
        let line = formatted + "\n"

        lock.lock()
        let path = lastLaunchLogURL.path
        let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_APPEND, mode_t(0o644))
        if fd >= 0 {
            line.withCString { ptr in
                let len = strlen(ptr)
                if len > 0 {
                    _ = Darwin.write(fd, ptr, len)
                }
            }
            Darwin.fsync(fd)
            Darwin.close(fd)
        }
        lock.unlock()

        LaunchDiagnosticsFeed.shared.append(formatted)
    }

    /// Reads at most the head (8 KB) + tail (56 KB) of `last_launch.log` so displaying logs in SwiftUI
    /// is always instantaneous and never freezes the main thread even if a log file is large.
    static func readLastLaunchLog(maxBytes: Int = 64 * 1024) -> String {
        lock.lock()
        defer { lock.unlock() }

        guard let attrs = try? FileManager.default.attributesOfItem(atPath: lastLaunchLogURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.intValue,
              fileSize > 0 else {
            return "暂无启动诊断记录。点击启动任意游戏后，系统会自动记录完整加载步骤与引擎输出。"
        }

        guard let fh = try? FileHandle(forReadingFrom: lastLaunchLogURL) else {
            return "无法读取诊断日志文件。"
        }
        defer { try? fh.close() }

        if fileSize <= maxBytes {
            let data = (try? fh.readToEnd()) ?? Data()
            let text = String(decoding: data, as: UTF8.self)
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "暂无启动诊断记录。"
                : text
        }

        let headLimit = 8192
        let tailLimit = max(8192, maxBytes - headLimit)
        let headData = (try? fh.read(upToCount: headLimit)) ?? Data()
        let tailOffset = UInt64(max(0, fileSize - tailLimit))
        try? fh.seek(toOffset: tailOffset)
        let tailData = (try? fh.readToEnd()) ?? Data()

        let headText = String(decoding: headData, as: UTF8.self)
        let tailText = String(decoding: tailData, as: UTF8.self)
        return """
        \(headText)
        ... [中间已省略 \(fileSize - headLimit - tailLimit) 字节，完整文件可点击右上角导出] ...
        \(tailText)
        """
    }

    private static func readPreviousTailLocked(maxTailBytes: Int, maxLines: Int) -> String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: lastLaunchLogURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.intValue,
              fileSize > 0,
              let fh = try? FileHandle(forReadingFrom: lastLaunchLogURL) else {
            return ""
        }
        defer { try? fh.close() }
        if fileSize > maxTailBytes {
            try? fh.seek(toOffset: UInt64(fileSize - maxTailBytes))
        }
        let data = (try? fh.readToEnd()) ?? Data()
        let raw = String(decoding: data, as: UTF8.self)
        let lines = raw
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !lines.isEmpty else { return "" }
        return lines.suffix(maxLines).joined(separator: "\n")
    }

    static func clearLog() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: lastLaunchLogURL)
        try? FileManager.default.removeItem(at: crashMarkerURL)
        LaunchDiagnosticsFeed.shared.reset()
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

    private static func trimOversizedLogIfNeededLocked() {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: lastLaunchLogURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.intValue,
              fileSize > 256 * 1024,
              let fh = try? FileHandle(forReadingFrom: lastLaunchLogURL) else {
            return
        }
        defer { try? fh.close() }
        // [Muse 2026-12-11] 原文：只保留头 8KB（headData = read(upToCount: 8192)，其余丢掉）；原因：崩溃往往在日志尾部，只留头就丢了最关键的尾部现场，改为头 4KB + 尾 56KB（总量 60KB，与原来 8KB 同量级，仍远小于 256KB 阈值）。
        // let headData = (try? fh.read(upToCount: 8192)) ?? Data()
        // try? fh.close()
        let headLimit = 4096
        let tailLimit = 56 * 1024
        let headData = (try? fh.read(upToCount: headLimit)) ?? Data()
        let tailOffset = max(0, fileSize - tailLimit)
        try? fh.seek(toOffset: UInt64(tailOffset))
        let tailData = (try? fh.readToEnd()) ?? Data()
        let notice = "\n[已自动截断旧版超大日志（原大小 \(fileSize) bytes，保留头部 \(headData.count) bytes + 尾部 \(tailData.count) bytes）]\n"
        var trimmed = headData
        trimmed.append(Data(notice.utf8))
        trimmed.append(tailData)
        try? trimmed.write(to: lastLaunchLogURL, options: .atomic)
    }

    private static func summarizeGameDirectory(atPath path: String) -> String {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return "(目录不可读)"
        }
        let sorted = items.sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
        let preview = sorted.prefix(24).map { entry -> String in
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return isDir ? "\(entry.lastPathComponent)/" : entry.lastPathComponent
        }
        let suffix = sorted.count > 24 ? " …(共 \(sorted.count) 项)" : " (共 \(sorted.count) 项)"
        return preview.joined(separator: ", ") + suffix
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

    /// One-shot async-signal-safe fatal signal & native backtrace writer.
    fileprivate static func writeFatalSignalAndBacktraceAsyncSafe(_ sig: Int32) {
        let msg: StaticString
        switch sig {
        case SIGSEGV: msg = "[CRASH][POSIX] Fatal signal SIGSEGV (segmentation fault / stack overflow)\n"
        case SIGABRT: msg = "[CRASH][POSIX] Fatal signal SIGABRT (abort / uncaught C++ exception)\n"
        case SIGBUS:  msg = "[CRASH][POSIX] Fatal signal SIGBUS (bus error / invalid memory mapping)\n"
        case SIGILL:  msg = "[CRASH][POSIX] Fatal signal SIGILL (illegal instruction)\n"
        case SIGTRAP: msg = "[CRASH][POSIX] Fatal signal SIGTRAP (trap / UIKit main-thread or fatal assertion)\n"
        case SIGFPE:  msg = "[CRASH][POSIX] Fatal signal SIGFPE (arithmetic exception)\n"
        default:      msg = "[CRASH][POSIX] Fatal signal received\n"
        }

        if let logPath = cLogPathBuffer {
            let fd = Darwin.open(logPath, O_WRONLY | O_CREAT | O_APPEND, mode_t(0o644))
            if fd >= 0 {
                _ = Darwin.write(fd, msg.utf8Start, msg.utf8CodeUnitCount)
                if let btBuf = backtraceBuffer {
                    let count = backtrace(btBuf, backtraceCapacity)
                    if count > 0 {
                        backtrace_symbols_fd(btBuf, count, fd)
                    }
                }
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
    if LaunchDiagnostics.fatalSignalHandled != 0 {
        Darwin._exit(128 + sig)
    }
    LaunchDiagnostics.fatalSignalHandled = 1
    LaunchDiagnostics.writeFatalSignalAndBacktraceAsyncSafe(sig)
    Darwin.signal(sig, nil)
    Darwin._exit(128 + sig)
}
