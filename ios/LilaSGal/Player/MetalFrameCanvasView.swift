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

/// Mode B host view: Metal renderer uploading RGBA8 / BGRA8 CPU frames into a GPU texture
/// with exact aspect-fit letterboxing and inverse coordinate mapping for touch input.
final class MetalFrameRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private var pipelineState: MTLRenderPipelineState?
    private var frameTexture: MTLTexture?
    private var texturePixelFormat: MTLPixelFormat = .rgba8Unorm
    private var forceOpaqueAlpha: Bool = true
    private var flipYAxis: Bool = false

    private(set) var sourceSize: CGSize = .zero
    var onFrameTick: ((MetalFrameRenderer) -> Void)?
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
        super.init()

        mtkView.device = device
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        mtkView.isPaused = false
        mtkView.enableSetNeedsDisplay = false
        mtkView.preferredFramesPerSecond = 60

        buildPipeline(for: mtkView)
    }

    private func buildPipeline(for view: MTKView) {
        guard let library = device.makeDefaultLibrary(),
              let vert = library.makeFunction(name: "lilas_quad_vertex"),
              let frag = library.makeFunction(name: "lilas_quad_fragment") else {
            return
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vert
        desc.fragmentFunction = frag
        desc.colorAttachments[0].pixelFormat = view.colorPixelFormat
        pipelineState = try? device.makeRenderPipelineState(descriptor: desc)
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
        guard width > 0, height > 0 else { return }
        let desiredFormat: MTLPixelFormat = isBGRA ? .bgra8Unorm : .rgba8Unorm
        if frameTexture == nil
            || frameTexture?.width != width
            || frameTexture?.height != height
            || texturePixelFormat != desiredFormat {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: desiredFormat,
                width: width,
                height: height,
                mipmapped: false
            )
            desc.usage = [.shaderRead]
            frameTexture = device.makeTexture(descriptor: desc)
            texturePixelFormat = desiredFormat
            sourceSize = CGSize(width: width, height: height)
        }
        forceOpaqueAlpha = forceOpaque
        flipYAxis = flipY
        frameTexture?.replace(
            region: MTLRegionMake2D(0, 0, width, height),
            mipmapLevel: 0,
            withBytes: pixels,
            bytesPerRow: strideBytes
        )
    }

    /// Maps a point in UIKit view points into exact displayed frame pixel coordinates.
    func mapViewPointToFramePixel(_ point: CGPoint, in viewSize: CGSize) -> CGPoint? {
        guard sourceSize.width > 0, sourceSize.height > 0,
              viewSize.width > 0, viewSize.height > 0 else {
            return nil
        }
        let srcAspect = sourceSize.width / sourceSize.height
        let dstAspect = viewSize.width / viewSize.height

        let renderW: CGFloat
        let renderH: CGFloat
        let offsetX: CGFloat
        let offsetY: CGFloat

        if srcAspect > dstAspect {
            renderW = viewSize.width
            renderH = viewSize.width / srcAspect
            offsetX = 0
            offsetY = (viewSize.height - renderH) * 0.5
        } else {
            renderH = viewSize.height
            renderW = viewSize.height * srcAspect
            offsetX = (viewSize.width - renderW) * 0.5
            offsetY = 0
        }

        let u = min(max((point.x - offsetX) / renderW, 0), 1)
        let v = min(max((point.y - offsetY) / renderH, 0), 1)
        return CGPoint(x: u * sourceSize.width, y: v * sourceSize.height)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        let scale = view.window?.screen.scale ?? UIScreen.main.scale
        onDrawableResize?(size, scale)
    }

    func draw(in view: MTKView) {
        onFrameTick?(self)

        guard let drawable = view.currentDrawable,
              let renderPass = view.currentRenderPassDescriptor,
              let cmdBuf = commandQueue.makeCommandBuffer(),
              let encoder = cmdBuf.makeRenderCommandEncoder(descriptor: renderPass) else {
            return
        }

        if let pipeline = pipelineState, let tex = frameTexture, sourceSize.width > 0, sourceSize.height > 0 {
            let viewW = max(1.0, Float(view.drawableSize.width))
            let viewH = max(1.0, Float(view.drawableSize.height))
            let srcAspect = Float(sourceSize.width / sourceSize.height)
            let dstAspect = viewW / viewH
            var scale = SIMD2<Float>(1, 1)
            if srcAspect > dstAspect {
                scale.y = dstAspect / srcAspect
            } else {
                scale.x = srcAspect / dstAspect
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
        cmdBuf.present(drawable)
        cmdBuf.commit()
    }
}

struct MetalFrameCanvasView: UIViewRepresentable {
    var onRendererReady: ((MetalFrameRenderer, CGSize, CGFloat) -> Void)?
    var onFrameTick: ((MetalFrameRenderer) -> Void)?
    var onDrawableResize: ((CGSize, CGFloat) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.backgroundColor = .black
        if let renderer = MetalFrameRenderer(mtkView: view) {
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
        }
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.renderer?.onFrameTick = onFrameTick
        context.coordinator.renderer?.onDrawableResize = onDrawableResize
    }

    final class Coordinator {
        var renderer: MetalFrameRenderer?
    }
}
