import Metal
import MetalKit
import QuartzCore
import SwiftUI
import UIKit

/// Mode A host view: a `UIView` backed directly by `CAMetalLayer`.
/// Lent to wgpu-based engines (`ethornell-rs`, `siglus_rs`, `rfvp`, `ruffle`).
final class NativeMetalLayerUIView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }

    var metalLayer: CAMetalLayer? { layer as? CAMetalLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        metalLayer?.pixelFormat = .bgra8Unorm
        metalLayer?.framebufferOnly = true
        metalLayer?.contentsScale = UIScreen.main.scale
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = window?.screen.scale ?? UIScreen.main.scale
        metalLayer?.contentsScale = scale
        metalLayer?.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }
}

// [Muse 2026-12-11] 注释：NativeMetalHostView 现状——见 PlayerContainerView.playerSurface 的说明；当前无任何已安装引擎使用它（都走 MetalFrameCanvasView），本 struct 仅保留作未来 wgpu 引擎接线用，不删除。
struct NativeMetalHostView: UIViewRepresentable {
    var onSurfaceReady: ((UIView, CGSize, CGFloat) -> Void)?

    func makeUIView(context: Context) -> NativeMetalLayerUIView {
        NativeMetalLayerUIView()
    }

    func updateUIView(_ uiView: NativeMetalLayerUIView, context: Context) {
        let scale = uiView.window?.screen.scale ?? UIScreen.main.scale
        let pixelSize = CGSize(width: uiView.bounds.width * scale, height: uiView.bounds.height * scale)
        if pixelSize.width > 0 && pixelSize.height > 0 {
            onSurfaceReady?(uiView, pixelSize, scale)
        }
    }
}

/// Mode B host view: Metal renderer uploading RGBA8 / BGRA8 CPU frames into a single reused
/// GPU texture with adaptive idle frame-rate pacing (60Hz active -> 15Hz static dialogue to
/// minimize battery & thermal load) and exact aspect-fit / aspect-fill touch coordinate mapping.
final class MetalFrameRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private weak var hostView: MTKView?
    private var pipelineState: MTLRenderPipelineState?
    // [Muse 2026-12-11] 新增：管线创建失败的可观测状态；原因：原来 buildPipeline 失败只静默黑屏，PlayerContainerView 诊断里看不到。
    private(set) var lastPipelineError: String?
    private static let ringCapacity = 3
    private var textureRing: [MTLTexture?] = [nil, nil, nil]
    private var ringWriteIndex: Int = 0
    private var currentTexture: MTLTexture?
    private let inFlightSemaphore = DispatchSemaphore(value: 3)
    private var texturePixelFormat: MTLPixelFormat = .rgba8Unorm
    private var forceOpaqueAlpha: Bool = true
    private var flipYAxis: Bool = false
    private var unchangedStreak: Int = 0
    private var pendingStreak: Int = 0

    var aspectFill: Bool = false
    private(set) var sourceSize: CGSize = .zero
    var onFrameTick: ((MetalFrameRenderer) -> FramePollOutcome)?
    var onDrawableResize: ((CGSize, CGFloat) -> Void)?

    struct ViewportUniforms {
        var scale: SIMD2<Float>
        var alphaMode: UInt32
        var flipY: UInt32
    }

    init?(mtkView: MTKView) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            return nil
        }
        self.device = device
        self.commandQueue = queue
        self.hostView = mtkView
        super.init()

        mtkView.device = device
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        mtkView.isPaused = false
        mtkView.enableSetNeedsDisplay = false
        mtkView.preferredFramesPerSecond = 60

        buildPipeline(for: mtkView)
    }

    /// Immediately restores 60Hz rendering on user touch or menu dismissal for zero input lag.
    func wakeHighRefreshRate() {
        unchangedStreak = 0
        pendingStreak = 0
        if let view = hostView, view.preferredFramesPerSecond != 60 {
            view.preferredFramesPerSecond = 60
        }
    }

    private func buildPipeline(for view: MTKView) {
        // [Muse 2026-12-11] 原文：guard let library/vert/frag else { return }，且 makeRenderPipelineState 用 try? 吞错；原因：失败时 pipelineState 保持 nil、draw 只清屏，静默黑屏无从诊断；改为分步记错并写进 LaunchDiagnostics。
        // guard let library = device.makeDefaultLibrary(),
        //       let vert = library.makeFunction(name: "lilas_quad_vertex"),
        //       let frag = library.makeFunction(name: "lilas_quad_fragment") else {
        //     return
        // }
        guard let library = device.makeDefaultLibrary() else {
            let msg = "makeDefaultLibrary() 返回 nil（未找到默认 Metal 库）"
            lastPipelineError = msg
            LaunchDiagnostics.log("[Metal] pipeline FAILED: \(msg)")
            return
        }
        guard let vert = library.makeFunction(name: "lilas_quad_vertex") else {
            let msg = "未找到顶点函数 lilas_quad_vertex"
            lastPipelineError = msg
            LaunchDiagnostics.log("[Metal] pipeline FAILED: \(msg)")
            return
        }
        guard let frag = library.makeFunction(name: "lilas_quad_fragment") else {
            let msg = "未找到片元函数 lilas_quad_fragment"
            lastPipelineError = msg
            LaunchDiagnostics.log("[Metal] pipeline FAILED: \(msg)")
            return
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vert
        desc.fragmentFunction = frag
        desc.colorAttachments[0].pixelFormat = view.colorPixelFormat
        do {
            pipelineState = try device.makeRenderPipelineState(descriptor: desc)
        } catch {
            // [Muse 2026-12-11] 原文：pipelineState = try? device.makeRenderPipelineState(descriptor: desc)；原因：try? 会吞掉创建失败的具体错误。
            // pipelineState = try? device.makeRenderPipelineState(descriptor: desc)
            let msg = "makeRenderPipelineState 失败：\(error.localizedDescription)"
            lastPipelineError = msg
            LaunchDiagnostics.log("[Metal] pipeline FAILED: \(msg)")
        }
    }

    func uploadFrame(
        pixels: UnsafeRawPointer,
        width: Int,
        height: Int,
        strideBytes: Int,
        isBGRA: Bool = false,
        forceOpaque: Bool = true,
        flipY: Bool = false
    ) {
        guard width > 0, height > 0, width <= 8192, height <= 8192, strideBytes >= width * 4 else { return }
        let desiredFormat: MTLPixelFormat = isBGRA ? .bgra8Unorm : .rgba8Unorm
        if Int(sourceSize.width) != width || Int(sourceSize.height) != height || texturePixelFormat != desiredFormat {
            textureRing = [nil, nil, nil]
            currentTexture = nil
            texturePixelFormat = desiredFormat
            sourceSize = CGSize(width: width, height: height)
        }
        ringWriteIndex = (ringWriteIndex + 1) % Self.ringCapacity
        let slotTex: MTLTexture
        if let existing = textureRing[ringWriteIndex],
           existing.width == width,
           existing.height == height,
           existing.pixelFormat == desiredFormat {
            slotTex = existing
        } else {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: desiredFormat,
                width: width,
                height: height,
                mipmapped: false
            )
            desc.usage = [.shaderRead]
            guard let created = device.makeTexture(descriptor: desc) else { return }
            textureRing[ringWriteIndex] = created
            slotTex = created
        }
        forceOpaqueAlpha = forceOpaque
        flipYAxis = flipY
        slotTex.replace(
            region: MTLRegionMake2D(0, 0, width, height),
            mipmapLevel: 0,
            withBytes: pixels,
            bytesPerRow: strideBytes
        )
        currentTexture = slotTex
    }

    /// Maps a point in UIKit view points into exact displayed frame pixel coordinates
    /// matching both aspect-fit and aspect-fill viewport projection.
    func mapViewPointToFramePixel(_ point: CGPoint, in viewSize: CGSize) -> CGPoint? {
        guard sourceSize.width > 0, sourceSize.height > 0,
              viewSize.width > 0, viewSize.height > 0 else {
            return nil
        }
        let srcAspect = sourceSize.width / sourceSize.height
        let dstAspect = viewSize.width / viewSize.height

        let renderW: CGFloat
        let renderH: CGFloat

        if aspectFill {
            if srcAspect > dstAspect {
                renderH = viewSize.height
                renderW = viewSize.height * srcAspect
            } else {
                renderW = viewSize.width
                renderH = viewSize.width / srcAspect
            }
        } else {
            if srcAspect > dstAspect {
                renderW = viewSize.width
                renderH = viewSize.width / srcAspect
            } else {
                renderH = viewSize.height
                renderW = viewSize.height * srcAspect
            }
        }

        let offsetX = (viewSize.width - renderW) * 0.5
        let offsetY = (viewSize.height - renderH) * 0.5
        let u = min(max((point.x - offsetX) / renderW, 0), 1)
        let v = min(max((point.y - offsetY) / renderH, 0), 1)
        return CGPoint(x: u * sourceSize.width, y: v * sourceSize.height)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        let scale = view.window?.screen.scale ?? UIScreen.main.scale
        if abs(view.contentScaleFactor - scale) > 0.01 {
            view.contentScaleFactor = scale
        }
        LaunchDiagnostics.log("[Metal] drawableResize \(Int(size.width))x\(Int(size.height)) scale=\(scale) bounds=\(Int(view.bounds.width))x\(Int(view.bounds.height))")
        onDrawableResize?(size, scale)
    }

    func draw(in view: MTKView) {
        guard inFlightSemaphore.wait(timeout: .now()) == .success else { return }

        if let outcome = onFrameTick?(self) {
            switch outcome {
            case .ready:
                unchangedStreak = 0
                pendingStreak = 0
                if view.preferredFramesPerSecond != 60 {
                    view.preferredFramesPerSecond = 60
                }
            case .unchanged:
                unchangedStreak += 1
                pendingStreak = 0
                // After ~0.4s of static visual novel dialogue, lower idle polling to 15fps
                // to dramatically reduce GPU/CPU burn and heat.
                if unchangedStreak == 24 && view.preferredFramesPerSecond != 15 {
                    view.preferredFramesPerSecond = 15
                }
            case .pending:
                pendingStreak += 1
                if (currentTexture == nil || pendingStreak >= 24) && view.preferredFramesPerSecond != 15 {
                    view.preferredFramesPerSecond = 15
                }
            }
        }

        guard let drawable = view.currentDrawable,
              let renderPass = view.currentRenderPassDescriptor,
              let cmdBuf = commandQueue.makeCommandBuffer(),
              let encoder = cmdBuf.makeRenderCommandEncoder(descriptor: renderPass) else {
            inFlightSemaphore.signal()
            return
        }

        if let pipeline = pipelineState, let tex = currentTexture, sourceSize.width > 0, sourceSize.height > 0 {
            let viewW = max(1.0, Float(view.drawableSize.width))
            let viewH = max(1.0, Float(view.drawableSize.height))
            let srcAspect = Float(sourceSize.width / sourceSize.height)
            let dstAspect = viewW / viewH
            var scale = SIMD2<Float>(1, 1)
            if aspectFill {
                if srcAspect > dstAspect {
                    scale.x = srcAspect / dstAspect
                } else {
                    scale.y = dstAspect / srcAspect
                }
            } else {
                if srcAspect > dstAspect {
                    scale.y = dstAspect / srcAspect
                } else {
                    scale.x = srcAspect / dstAspect
                }
            }
            var uniforms = ViewportUniforms(
                scale: scale,
                alphaMode: forceOpaqueAlpha ? 1 : 0,
                flipY: flipYAxis ? 1 : 0
            )
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<ViewportUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ViewportUniforms>.stride, index: 0)
            encoder.setFragmentTexture(tex, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }

        encoder.endEncoding()
        let sem = inFlightSemaphore
        cmdBuf.addCompletedHandler { _ in sem.signal() }
        cmdBuf.present(drawable)
        cmdBuf.commit()
    }
}

struct MetalFrameCanvasView: UIViewRepresentable {
    var aspectFill: Bool = false
    var onRendererReady: ((MetalFrameRenderer, CGSize, CGFloat) -> Void)?
    var onFrameTick: ((MetalFrameRenderer) -> FramePollOutcome)?
    var onDrawableResize: ((CGSize, CGFloat) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        view.autoResizeDrawable = true
        view.contentScaleFactor = UIScreen.main.scale
        if let renderer = MetalFrameRenderer(mtkView: view) {
            renderer.aspectFill = aspectFill
            renderer.onFrameTick = onFrameTick
            renderer.onDrawableResize = onDrawableResize
            context.coordinator.renderer = renderer
            view.delegate = renderer
            let scale = UIScreen.main.scale
            let initialSize = view.drawableSize.width > 0
                ? view.drawableSize
                : CGSize(width: UIScreen.main.bounds.width * scale, height: UIScreen.main.bounds.height * scale)
            DispatchQueue.main.async {
                onRendererReady?(renderer, initialSize, scale)
            }
        } else {
            // [Muse 2026-12-11] 新增：renderer 创建失败时记日志；原因：原来 init? 返回 nil 时只剩一个黑 MTKView，无任何诊断。
            LaunchDiagnostics.log("[Metal] MetalFrameRenderer init FAILED: no Metal device or command queue")
        }
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        let scale = uiView.window?.screen.scale ?? UIScreen.main.scale
        if abs(uiView.contentScaleFactor - scale) > 0.01 {
            uiView.contentScaleFactor = scale
        }
        context.coordinator.renderer?.aspectFill = aspectFill
        context.coordinator.renderer?.onFrameTick = onFrameTick
        context.coordinator.renderer?.onDrawableResize = onDrawableResize
    }

    final class Coordinator {
        var renderer: MetalFrameRenderer?
    }
}
