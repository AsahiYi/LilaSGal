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

        // Ensure quick taps span at least ~2 engine frames (~38ms) so KAG/ButtonLayer & CMVS
        // process press before release instead of collapsing into 0ms.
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
