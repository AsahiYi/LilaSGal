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
        let view = NativeMetalLayerUIView()
        return view
    }

    func updateUIView(_ uiView: NativeMetalLayerUIView, context: Context) {
        let scale = uiView.window?.screen.scale ?? UIScreen.main.scale
        let pixelSize = CGSize(width: uiView.bounds.width * scale, height: uiView.bounds.height * scale)
        if pixelSize.width > 0 && pixelSize.height > 0 {
            onSurfaceReady?(uiView, pixelSize, scale)
        }
    }
}

/// Mode B host view: Metal renderer uploading RGBA8 CPU frames into a GPU texture
/// with aspect-fit letterboxing (ready for Stage 3 MetalFX / Anime4K upscaling).
final class MetalFrameRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private var pipelineState: MTLRenderPipelineState?
    private var frameTexture: MTLTexture?
    private var sourceSize: CGSize = .zero

    struct ViewportUniforms {
        var scale: SIMD2<Float>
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

    func uploadRGBA8Frame(pixels: UnsafeRawPointer, width: Int, height: Int, strideBytes: Int) {
        guard width > 0, height > 0 else { return }
        if frameTexture == nil || frameTexture?.width != width || frameTexture?.height != height {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm,
                width: width,
                height: height,
                mipmapped: false
            )
            desc.usage = [.shaderRead]
            frameTexture = device.makeTexture(descriptor: desc)
            sourceSize = CGSize(width: width, height: height)
        }
        frameTexture?.replace(
            region: MTLRegionMake2D(0, 0, width, height),
            mipmapLevel: 0,
            withBytes: pixels,
            bytesPerRow: strideBytes
        )
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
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
            var uniforms = ViewportUniforms(scale: scale)
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<ViewportUniforms>.stride, index: 0)
            encoder.setFragmentTexture(tex, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }

        encoder.endEncoding()
        cmdBuf.present(drawable)
        cmdBuf.commit()
    }
}

struct MetalFrameCanvasView: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.backgroundColor = .black
        if let renderer = MetalFrameRenderer(mtkView: view) {
            context.coordinator.renderer = renderer
            view.delegate = renderer
        }
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}

    final class Coordinator {
        var renderer: MetalFrameRenderer?
    }
}
