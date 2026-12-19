import Metal
import MetalKit
#if canImport(MetalFX) && !targetEnvironment(simulator)
import MetalFX
#endif
import QuartzCore
import SwiftUI
import UIKit

/// User-selectable Metal frame enhancement / upscaling modes for Mode B visual novel rendering.
enum MetalUpscaleMode: String, CaseIterable, Identifiable {
    static let preferenceKey = "lilas.player.upscaleMode"

    case native = "native"
    case cas = "cas"
    case metalFX = "metalfx"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .native:
            return "原生"
        case .cas:
            return "清透锐化"
        case .metalFX:
            return "硬件超分"
        }
    }

    var detailHint: String {
        switch self {
        case .native:
            return "Catmull-Rom 视网膜缩放，忠实还原原画。"
        case .cas:
            return "FidelityFX CAS 自适应锐化，文字立绘更清晰且无白边。"
        case .metalFX:
            return "Apple MetalFX GPU 空间超分，低分画面放大更顺滑（不支持时自动回退锐化）。"
        }
    }
}

/// Mode A host view: a `UIView` backed directly by `CAMetalLayer`.
/// Metal layer host reserved for direct GPU-surface engine plugins.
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

/// Mode B host view: Metal renderer uploading RGBA8 / BGRA8 CPU frames into a 3-slot reused
/// GPU texture ring with adaptive idle frame-rate pacing (60Hz active -> 15Hz static dialogue),
/// optional FidelityFX CAS sharpening and Apple MetalFX Spatial upscaling, and exact aspect-fit /
/// aspect-fill touch coordinate mapping.
final class MetalFrameRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private weak var hostView: MTKView?
    private var pipelineState: MTLRenderPipelineState?
    private var casPipelineState: MTLRenderPipelineState?
    private var linearPipelineState: MTLRenderPipelineState?
    private(set) var lastPipelineError: String?
    private(set) var activeUpscaleSummary: String = "Catmull-Rom"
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

    #if canImport(MetalFX) && !targetEnvironment(simulator)
    private var spatialScaler: MTLFXSpatialScaler?
    private var metalFXOutputTexture: MTLTexture?
    private var metalFXCacheKey: (Int, Int, Int, Int, MTLPixelFormat)?
    #endif

    var aspectFill: Bool = false {
        didSet {
            if oldValue != aspectFill {
                wakeHighRefreshRate()
            }
        }
    }

    var upscaleMode: MetalUpscaleMode = .native {
        didSet {
            if oldValue != upscaleMode {
                if upscaleMode != .metalFX {
                    releaseMetalFXCache()
                }
                wakeHighRefreshRate()
            }
        }
    }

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

    /// Immediately restores 60Hz rendering on user touch, filter change, or menu dismissal.
    func wakeHighRefreshRate() {
        unchangedStreak = 0
        pendingStreak = 0
        if let view = hostView, view.preferredFramesPerSecond != 60 {
            view.preferredFramesPerSecond = 60
        }
    }

    private func releaseMetalFXCache() {
        #if canImport(MetalFX) && !targetEnvironment(simulator)
        spatialScaler = nil
        metalFXOutputTexture = nil
        metalFXCacheKey = nil
        #endif
    }

    private func buildPipeline(for view: MTKView) {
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
            let msg = "makeRenderPipelineState 失败：\(error.localizedDescription)"
            lastPipelineError = msg
            LaunchDiagnostics.log("[Metal] pipeline FAILED: \(msg)")
        }

        if let casFrag = library.makeFunction(name: "lilas_quad_fragment_cas") {
            let casDesc = MTLRenderPipelineDescriptor()
            casDesc.vertexFunction = vert
            casDesc.fragmentFunction = casFrag
            casDesc.colorAttachments[0].pixelFormat = view.colorPixelFormat
            casPipelineState = try? device.makeRenderPipelineState(descriptor: casDesc)
        }

        if let linearFrag = library.makeFunction(name: "lilas_quad_fragment_linear") {
            let linDesc = MTLRenderPipelineDescriptor()
            linDesc.vertexFunction = vert
            linDesc.fragmentFunction = linearFrag
            linDesc.colorAttachments[0].pixelFormat = view.colorPixelFormat
            linearPipelineState = try? device.makeRenderPipelineState(descriptor: linDesc)
        }
    }

    #if canImport(MetalFX) && !targetEnvironment(simulator)
    private func prepareMetalFXOutput(
        for sourceTexture: MTLTexture,
        drawableSize: CGSize
    ) -> (MTLFXSpatialScaler, MTLTexture)? {
        guard MTLFXSpatialScalerDescriptor.supportsDevice(device) else {
            return nil
        }

        let inW = sourceTexture.width
        let inH = sourceTexture.height
        guard inW > 0, inH > 0, drawableSize.width > 0, drawableSize.height > 0 else {
            return nil
        }

        let srcAspect = Double(inW) / Double(inH)
        let dstAspect = Double(drawableSize.width) / Double(drawableSize.height)
        let rawTargetW: Double
        let rawTargetH: Double
        if aspectFill {
            if srcAspect > dstAspect {
                rawTargetH = Double(drawableSize.height)
                rawTargetW = rawTargetH * srcAspect
            } else {
                rawTargetW = Double(drawableSize.width)
                rawTargetH = rawTargetW / srcAspect
            }
        } else {
            if srcAspect > dstAspect {
                rawTargetW = Double(drawableSize.width)
                rawTargetH = rawTargetW / srcAspect
            } else {
                rawTargetH = Double(drawableSize.height)
                rawTargetW = rawTargetH * srcAspect
            }
        }

        // MetalFX Spatial requires output >= input and practical <= 4x / 4096px bounds.
        let maxW = min(4096, inW * 4)
        let maxH = min(4096, inH * 4)
        let outW = min(maxW, max(inW, Int(rawTargetW.rounded())))
        let outH = min(maxH, max(inH, Int(rawTargetH.rounded())))

        guard outW > inW || outH > inH else {
            return nil
        }

        let fmt = sourceTexture.pixelFormat
        if let key = metalFXCacheKey,
           key.0 == inW, key.1 == inH, key.2 == outW, key.3 == outH, key.4 == fmt,
           let scaler = spatialScaler,
           let outTex = metalFXOutputTexture {
            return (scaler, outTex)
        }

        let desc = MTLFXSpatialScalerDescriptor()
        desc.inputWidth = inW
        desc.inputHeight = inH
        desc.outputWidth = outW
        desc.outputHeight = outH
        desc.colorTextureFormat = fmt
        desc.outputTextureFormat = .bgra8Unorm
        desc.colorProcessingMode = .perceptual

        guard let scaler = desc.makeSpatialScaler(device: device) else {
            releaseMetalFXCache()
            return nil
        }

        let texDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: outW,
            height: outH,
            mipmapped: false
        )
        texDesc.storageMode = .private
        texDesc.usage = [.shaderRead, .renderTarget, .shaderWrite]
        guard let outTex = device.makeTexture(descriptor: texDesc) else {
            releaseMetalFXCache()
            return nil
        }

        spatialScaler = scaler
        metalFXOutputTexture = outTex
        metalFXCacheKey = (inW, inH, outW, outH, fmt)
        return (scaler, outTex)
    }
    #endif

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
            releaseMetalFXCache()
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
              let cmdBuf = commandQueue.makeCommandBuffer() else {
            inFlightSemaphore.signal()
            return
        }

        var presentTexture = currentTexture
        var activePipeline = pipelineState

        if let tex = currentTexture, sourceSize.width > 0, sourceSize.height > 0 {
            switch upscaleMode {
            case .native:
                activePipeline = pipelineState
                activeUpscaleSummary = "Catmull-Rom"
            case .cas:
                if let cas = casPipelineState {
                    activePipeline = cas
                    activeUpscaleSummary = "FidelityFX CAS"
                } else {
                    activePipeline = pipelineState
                    activeUpscaleSummary = "Catmull-Rom"
                }
            case .metalFX:
                var usedMetalFX = false
                #if canImport(MetalFX) && !targetEnvironment(simulator)
                if let (scaler, outTex) = prepareMetalFXOutput(for: tex, drawableSize: view.drawableSize),
                   let lin = linearPipelineState {
                    scaler.colorTexture = tex
                    scaler.inputContentWidth = tex.width
                    scaler.inputContentHeight = tex.height
                    scaler.outputTexture = outTex
                    scaler.encode(commandBuffer: cmdBuf)
                    presentTexture = outTex
                    activePipeline = lin
                    activeUpscaleSummary = "MetalFX (\(tex.width)x\(tex.height) -> \(outTex.width)x\(outTex.height))"
                    usedMetalFX = true
                }
                #endif
                if !usedMetalFX {
                    if let cas = casPipelineState {
                        activePipeline = cas
                        activeUpscaleSummary = "FidelityFX CAS (Fallback)"
                    } else {
                        activePipeline = pipelineState
                        activeUpscaleSummary = "Catmull-Rom"
                    }
                }
            }
        }

        guard let encoder = cmdBuf.makeRenderCommandEncoder(descriptor: renderPass) else {
            inFlightSemaphore.signal()
            return
        }

        if let pipeline = activePipeline, let tex = presentTexture, sourceSize.width > 0, sourceSize.height > 0 {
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
    var upscaleMode: MetalUpscaleMode = .native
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
            renderer.upscaleMode = upscaleMode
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
        context.coordinator.renderer?.upscaleMode = upscaleMode
        context.coordinator.renderer?.onFrameTick = onFrameTick
        context.coordinator.renderer?.onDrawableResize = onDrawableResize
    }

    final class Coordinator {
        var renderer: MetalFrameRenderer?
    }
}
