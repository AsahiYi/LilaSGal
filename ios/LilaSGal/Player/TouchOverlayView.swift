import QuartzCore
import SwiftUI
import UIKit
import WebKit

/// Custom local URL scheme handler (`lilas-game://local/...`) for HTML5 visual novel & ADV
/// engines (TyranoScript v4/v5, RPG Maker MV/MZ, WebGAL).
/// Eliminates `file://` CORS blocks on `fetch()` / `XMLHttpRequest` / WebGL textures, supports
/// HTTP 206 byte-range audio/video streaming, and resolves Windows case-insensitive asset paths on APFS.
private final class LocalGameSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "lilas-game"
    static let host = "local"

    private let rootURL: URL
    private let rootStandardPath: String
    private let ioQueue = DispatchQueue(label: "com.lilasgal.webengine.io", qos: .userInitiated)
    private let lock = NSLock()
    private var cancelledTasks = Set<ObjectIdentifier>()

    init(rootURL: URL) {
        self.rootURL = rootURL.standardizedFileURL
        let path = self.rootURL.path
        self.rootStandardPath = path.hasSuffix("/") ? path : path + "/"
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        let request = urlSchemeTask.request
        guard let url = request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }

        ioQueue.async { [weak self] in
            guard let self else { return }
            if self.consumeCancelled(taskID) { return }

            let rawPath = url.path
                .replacingOccurrences(of: "\\", with: "/")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let fileURL = self.resolveSafeFile(relativePath: rawPath) else {
                LaunchDiagnostics.log("[WARN][WebView] 404 Not Found: /\(rawPath)")
                self.finish(taskID: taskID, task: urlSchemeTask, statusCode: 404, mime: "text/plain", headers: [:], data: Data())
                return
            }

            do {
                let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
                let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                let mime = Self.mimeType(for: fileURL.pathExtension.lowercased())

                if let rangeHeader = request.value(forHTTPHeaderField: "Range"),
                   let (start, end) = Self.parseByteRange(rangeHeader, fileSize: fileSize),
                   fileSize > 0 {
                    let length = Int(end - start + 1)
                    let handle = try FileHandle(forReadingFrom: fileURL)
                    defer { try? handle.close() }
                    try handle.seek(toOffset: UInt64(start))
                    let slice = try handle.read(upToCount: length) ?? Data()
                    let headers: [String: String] = [
                        "Content-Type": mime,
                        "Content-Length": "\(slice.count)",
                        "Accept-Ranges": "bytes",
                        "Content-Range": "bytes \(start)-\(start + Int64(slice.count) - 1)/\(fileSize)",
                        "Access-Control-Allow-Origin": "*",
                        "Cache-Control": "no-cache",
                    ]
                    self.finish(taskID: taskID, task: urlSchemeTask, statusCode: 206, mime: mime, headers: headers, data: slice)
                } else {
                    let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
                    let headers: [String: String] = [
                        "Content-Type": mime,
                        "Content-Length": "\(data.count)",
                        "Accept-Ranges": "bytes",
                        "Access-Control-Allow-Origin": "*",
                        "Cache-Control": "no-cache",
                    ]
                    self.finish(taskID: taskID, task: urlSchemeTask, statusCode: 200, mime: mime, headers: headers, data: data)
                }
            } catch {
                LaunchDiagnostics.log("[ERR][WebView] 500 I/O error reading /\(rawPath): \(error.localizedDescription)")
                self.finish(taskID: taskID, task: urlSchemeTask, statusCode: 500, mime: "text/plain", headers: [:], data: Data())
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        lock.lock()
        cancelledTasks.insert(taskID)
        lock.unlock()
    }

    private func consumeCancelled(_ taskID: ObjectIdentifier) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelledTasks.remove(taskID) != nil
    }

    private func finish(
        taskID: ObjectIdentifier,
        task: WKURLSchemeTask,
        statusCode: Int,
        mime: String,
        headers: [String: String],
        data: Data
    ) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let cancelled = self.cancelledTasks.remove(taskID) != nil
            self.lock.unlock()
            guard !cancelled, let url = task.request.url else { return }
            var fullHeaders = headers
            if fullHeaders["Content-Type"] == nil {
                fullHeaders["Content-Type"] = mime
            }
            if let resp = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: fullHeaders
            ) {
                task.didReceive(resp)
            }
            if !data.isEmpty {
                task.didReceive(data)
            }
            task.didFinish()
        }
    }

    private func resolveSafeFile(relativePath: String) -> URL? {
        let fm = FileManager.default
        let direct = rootURL.appendingPathComponent(relativePath).standardizedFileURL
        guard direct.path.hasPrefix(rootStandardPath) else { return nil }
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: direct.path, isDirectory: &isDir), !isDir.boolValue {
            return direct
        }
        // Case-insensitive path walk fallback for Windows-authored asset trees on case-sensitive iOS APFS
        let components = relativePath.split(separator: "/").map(String.init)
        guard !components.isEmpty else { return nil }
        var current = rootURL
        for comp in components {
            let exact = current.appendingPathComponent(comp)
            if fm.fileExists(atPath: exact.path) {
                current = exact
                continue
            }
            guard let items = try? fm.contentsOfDirectory(atPath: current.path),
                  let match = items.first(where: { $0.caseInsensitiveCompare(comp) == .orderedSame }) else {
                return nil
            }
            current = current.appendingPathComponent(match)
        }
        let resolved = current.standardizedFileURL
        guard resolved.path.hasPrefix(rootStandardPath),
              fm.fileExists(atPath: resolved.path, isDirectory: &isDir),
              !isDir.boolValue else {
            return nil
        }
        return resolved
    }

    private static let maxOpenEndedRangeChunkBytes: Int64 = 2 * 1024 * 1024

    private static func parseByteRange(_ header: String, fileSize: Int64) -> (Int64, Int64)? {
        guard header.hasPrefix("bytes="), fileSize > 0 else { return nil }
        let spec = header.dropFirst("bytes=".count).split(separator: ",").first.map(String.init) ?? ""
        let parts = spec.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return nil }
        let start: Int64
        let end: Int64
        if let s = Int64(parts[0]) {
            start = max(0, s)
            if let explicitEnd = Int64(parts[1]) {
                end = min(fileSize - 1, explicitEnd)
            } else {
                // Clamp open-ended `Range: bytes=0-` probes to 2 MB chunks so large videos never OOM.
                end = min(fileSize - 1, start + maxOpenEndedRangeChunkBytes - 1)
            }
        } else if let suffix = Int64(parts[1]), suffix > 0 {
            let clampedSuffix = min(suffix, maxOpenEndedRangeChunkBytes)
            start = max(0, fileSize - clampedSuffix)
            end = fileSize - 1
        } else {
            return nil
        }
        return start <= end && start < fileSize ? (start, end) : nil
    }

    private static func mimeType(for ext: String) -> String {
        switch ext {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "txt", "ks", "csv", "tjs": return "text/plain; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "bmp": return "image/bmp"
        case "ogg", "oga": return "audio/ogg"
        case "m4a": return "audio/mp4"
        case "mp3": return "audio/mpeg"
        case "wav": return "audio/wav"
        case "mp4", "m4v": return "video/mp4"
        case "webm": return "video/webm"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "ttf": return "font/ttf"
        case "otf": return "font/otf"
        case "wasm": return "application/wasm"
        default: return "application/octet-stream"
        }
    }
}

/// Mode C host view: isolated local-scheme WKWebView for TyranoScript, RPG Maker MV/MZ, and WebGAL,
/// with full LaunchDiagnostics capture (session header, 404 asset misses, JS runtime errors, navigation failures).
struct TyranoWebPlayerView: UIViewRepresentable {
    let entryURL: URL
    let readAccessRoot: URL
    var gameTitle: String = ""
    var engineId: String = "webview"

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        private var errorCount = 0

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "ariasDiag", let body = message.body as? String, !body.isEmpty else { return }
            guard errorCount < 80 else { return }
            errorCount += 1
            LaunchDiagnostics.log("[ERR][WebView-JS] \(body)")
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            LaunchDiagnostics.log("[INFO][WebView] didFinish url=\(webView.url?.path ?? "(nil)") title=\(webView.title ?? "")")
            LaunchDiagnostics.flushLog()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            LaunchDiagnostics.log("[ERR][WebView] didFail navigation: \(error.localizedDescription)")
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            LaunchDiagnostics.log("[ERR][WebView] didFailProvisionalNavigation: \(error.localizedDescription)")
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            LaunchDiagnostics.log("[CRASH][WebView] WKWebView WebContent process terminated (likely iOS memory pressure)")
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        LaunchDiagnostics.beginLaunchSession(
            gameTitle: gameTitle.isEmpty ? readAccessRoot.lastPathComponent : gameTitle,
            engineId: engineId,
            frameworkName: "WKWebView",
            gamePath: readAccessRoot.path
        )

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let handler = LocalGameSchemeHandler(rootURL: readAccessRoot)
        config.setURLSchemeHandler(handler, forURLScheme: LocalGameSchemeHandler.scheme)

        let diagJS = """
        (function(){
          function send(msg){
            try{ window.webkit.messageHandlers.ariasDiag.postMessage(String(msg).slice(0, 600)); }catch(e){}
          }
          window.addEventListener('error', function(e){
            send('window.error: ' + (e.message || e) + ' @ ' + (e.filename || '') + ':' + (e.lineno || 0));
          });
          window.addEventListener('unhandledrejection', function(e){
            send('unhandledrejection: ' + (e.reason && e.reason.stack ? e.reason.stack : e.reason));
          });
          var origErr = console.error;
          console.error = function(){
            try{ send('console.error: ' + Array.prototype.slice.call(arguments).join(' ')); }catch(e){}
            if (origErr) return origErr.apply(console, arguments);
          };
        })();
        """
        config.userContentController.add(context.coordinator, name: "ariasDiag")
        config.userContentController.addUserScript(
            WKUserScript(source: diagJS, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never

        let rootPath = readAccessRoot.standardizedFileURL.path
        let entryPath = entryURL.standardizedFileURL.path
        let relPath: String
        if entryPath.hasPrefix(rootPath) {
            relPath = String(entryPath.dropFirst(rootPath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        } else {
            relPath = entryURL.lastPathComponent
        }
        var comps = URLComponents()
        comps.scheme = LocalGameSchemeHandler.scheme
        comps.host = LocalGameSchemeHandler.host
        comps.path = "/" + relPath
        if let schemeURL = comps.url {
            LaunchDiagnostics.log("[INFO][WebView] Loading \(schemeURL.absoluteString)")
            webView.load(URLRequest(url: schemeURL))
        } else {
            LaunchDiagnostics.log("[INFO][WebView] Loading fileURL \(entryURL.lastPathComponent)")
            webView.loadFileURL(entryURL, allowingReadAccessTo: readAccessRoot)
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "ariasDiag")
        uiView.navigationDelegate = nil
        uiView.stopLoading()
        uiView.loadHTMLString("", baseURL: nil)
    }
}

/// Interactive touch & gesture overlay:
/// - 1-finger touch down / drag / up -> real primary pointer (click, hover, drag sliders)
/// - 2-finger tap -> secondary click (right-click game menu)
/// - 2-finger vertical drag -> mouse wheel (backlog scroll)
/// - 3-finger tap -> open AriaS in-game control menu
final class TouchOverlayUIView: UIView {
    var onPrimaryDown: ((CGPoint, CGSize) -> Void)?
    var onPrimaryMove: ((CGPoint, CGSize) -> Void)?
    var onPrimaryUp: ((CGPoint, CGSize) -> Void)?
    var onPrimaryCancel: (() -> Void)?
    var onSecondaryTap: ((CGPoint, CGSize) -> Void)?
    var onWheelDelta: ((CGFloat, CGPoint, CGSize) -> Void)?
    var onOpenMenu: (() -> Void)?
    var isInputEnabled: Bool = true {
        didSet {
            if !isInputEnabled {
                abortActivePrimaryIfNeeded()
            }
        }
    }

    private var activeSingleTouch: UITouch?
    private var isPrimaryButtonDown = false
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
        if isPrimaryButtonDown {
            isPrimaryButtonDown = false
            onPrimaryUp?(pending.point, pending.size)
        }
    }

    private func abortActivePrimaryIfNeeded() {
        pendingPrimaryUp?.workItem.cancel()
        pendingPrimaryUp = nil
        activeSingleTouch = nil
        if isPrimaryButtonDown {
            isPrimaryButtonDown = false
            onPrimaryCancel?()
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isInputEnabled else { return nil }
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
            abortActivePrimaryIfNeeded()
            return
        }
        guard let touch = touches.first else { return }
        flushPendingPrimaryUpIfNeeded()
        activeSingleTouch = touch
        isPrimaryButtonDown = true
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

        // Ensure quick taps span at least ~2 engine frames (~38ms) so KAG/ButtonLayer & CMVS
        // process press before release instead of collapsing into 0ms.
        let minHoldSec: CFTimeInterval = 0.038
        let elapsed = CACurrentMediaTime() - primaryDownTimestamp
        if elapsed < minHoldSec {
            let delay = minHoldSec - elapsed
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.pendingPrimaryUp = nil
                if self.isPrimaryButtonDown {
                    self.isPrimaryButtonDown = false
                    self.onPrimaryUp?(pt, sz)
                }
            }
            pendingPrimaryUp = (pt, sz, item)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        } else if isPrimaryButtonDown {
            isPrimaryButtonDown = false
            onPrimaryUp?(pt, sz)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        abortActivePrimaryIfNeeded()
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
