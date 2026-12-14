import CoreGraphics
import Metal
import MetalKit
import QuartzCore
import SwiftUI
import UIKit

/// Concrete 2K visual skin for the LilaS Scheme C launch animation.
enum BrandIntroSkin: String, CaseIterable, Identifiable {
    case darkHD = "dark_hd"
    case lightOutlineHD = "light_outline_hd"
    case lightSolidHD = "light_solid_hd"

    var id: String { rawValue }

    var isLight: Bool { self != .darkHD }

    var title: String {
        switch self {
        case .darkHD: return "深色模式 · 纯黑底"
        case .lightOutlineHD: return "浅色模式 · 白底镂空线描"
        case .lightSolidHD: return "跟随系统 · 白底雅灰实心"
        }
    }

    var shortLabel: String {
        switch self {
        case .darkHD: return "纯黑底"
        case .lightOutlineHD: return "镂空线描"
        case .lightSolidHD: return "雅灰实心"
        }
    }

    var boundAppearanceMode: AppearanceMode {
        switch self {
        case .darkHD: return .dark
        case .lightOutlineHD: return .light
        case .lightSolidHD: return .system
        }
    }

    var subtitle: String {
        switch self {
        case .darkHD: return "深色外观专属 · 纯黑幕布与雪白花体"
        case .lightOutlineHD: return "浅色外观专属 · 铜版画双细线镂空"
        case .lightSolidHD: return "跟随系统专属 · 深丁香雾灰实心花体"
        }
    }

    @MainActor private static var thumbnailCache: [BrandIntroSkin: UIImage] = [:]

    @MainActor var fullArtworkImage: UIImage? {
        if let cached = Self.thumbnailCache[self] {
            return cached
        }
        guard let full = loadBrandUIImage(named: "\(rawValue)_full") else { return nil }
        let targetSide: CGFloat = 256
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: targetSide, height: targetSide))
        let thumb = renderer.image { _ in
            full.draw(in: CGRect(x: 0, y: 0, width: targetSide, height: targetSide))
        }
        Self.thumbnailCache[self] = thumb
        return thumb
    }

    var backdropColor: Color {
        isLight ? .white : .black
    }

    /// 1-to-1 mapping from the user's selected AppearanceMode to its dedicated 2K brand animation skin.
    static func forAppearance(_ mode: AppearanceMode) -> BrandIntroSkin {
        switch mode {
        case .light: return .lightOutlineHD
        case .dark: return .darkHD
        case .system: return .lightSolidHD
        }
    }
}

// MARK: - Metadata & Resource Loader

private struct BrandIntroMeta: Decodable {
    struct MiniFlower: Decodable {
        let name: String
        let cx: Double
        let cy: Double
        let r: Double
    }
    struct FallingPetal: Decodable {
        let x: Double
        let y: Double
        let w: Double
        let h: Double
        let cx: Double
        let cy: Double
    }
    struct Point2D: Decodable {
        let x: Double
        let y: Double
    }

    let canvas: Double
    let miniFlowers: [MiniFlower]
    let fallingPetal: FallingPetal
    let mainFlowerCenter: Point2D
    let textPenPath: [[Double]]

    static let shared: BrandIntroMeta? = {
        guard let url = brandResourceURL(named: "lilas_intro_meta", ext: "json"),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(BrandIntroMeta.self, from: data)
    }()
}

private func brandResourceURL(named name: String, ext: String) -> URL? {
    if let direct = Bundle.main.url(forResource: name, withExtension: ext) {
        return direct
    }
    return Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "BrandIntro")
}

private func loadBrandUIImage(named name: String) -> UIImage? {
    guard let url = brandResourceURL(named: name, ext: "png") else { return nil }
    return UIImage(contentsOfFile: url.path)
}

private func makePremultipliedTexture(device: MTLDevice, named name: String) -> MTLTexture? {
    // Use UIImage(contentsOfFile:) rather than CGImage(pngDataProviderSource:) because Xcode's
    // `copypng -compress` packs iOS bundle PNGs into Apple's CgBI format which raw libpng refuses.
    guard let url = brandResourceURL(named: name, ext: "png"),
          let cgImage = UIImage(contentsOfFile: url.path)?.cgImage else {
        return nil
    }
    let width = cgImage.width
    let height = cgImage.height
    guard width > 0, height > 0 else { return nil }

    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    guard let ctx = CGContext(
        data: &pixels,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        return nil
    }
    ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
    ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

    let desc = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .rgba8Unorm,
        width: width,
        height: height,
        mipmapped: false
    )
    desc.usage = [.shaderRead]
    guard let tex = device.makeTexture(descriptor: desc) else { return nil }
    tex.replace(
        region: MTLRegionMake2D(0, 0, width, height),
        mipmapLevel: 0,
        withBytes: pixels,
        bytesPerRow: bytesPerRow
    )
    return tex
}

// MARK: - Timing Helpers (1:1 with Scheme C HD Director)

private enum IntroMath {
    static let baseDuration: Double = 2.35
    static let landT: Double = 0.62
    static let exitStartBase: Double = 1.94

    static func totalDuration(holdExtra: Double) -> Double {
        baseDuration + max(0.0, holdExtra)
    }

    /// Maps wall elapsed time into canonical animation time (`0..2.35`), inserting an optional
    /// crisp peak-clarity hold at `t = 1.94` so Settings preview displays the full uncut emblem
    /// cleanly before the exit petals drift away.
    static func canonicalTime(elapsed raw: Double, holdExtra: Double) -> Double {
        let h = max(0.0, holdExtra)
        if h <= 0.001 || raw <= exitStartBase {
            return min(baseDuration, max(0.0, raw))
        }
        if raw <= exitStartBase + h {
            return exitStartBase
        }
        return min(baseDuration, raw - h)
    }

    static func clamp01(_ x: Double) -> Double {
        max(0.0, min(1.0, x))
    }

    static func seg(_ t: Double, _ a: Double, _ b: Double) -> Double {
        clamp01((t - a) / (b - a))
    }

    static func easeOutCubic(_ x: Double) -> Double {
        1.0 - pow(1.0 - x, 3.0)
    }

    static func easeInOutCubic(_ x: Double) -> Double {
        x < 0.5 ? 4.0 * x * x * x : 1.0 - pow(-2.0 * x + 2.0, 3.0) / 2.0
    }

    static func easeOutBack(_ x: Double) -> Double {
        let c1 = 1.85
        let c3 = c1 + 1.0
        return 1.0 + c3 * pow(x - 1.0, 3.0) + c1 * pow(x - 1.0, 2.0)
    }

    static func samplePath(_ pts: [[Double]], progress p: Double) -> CGPoint {
        guard pts.count >= 2 else { return .zero }
        let f = clamp01(p) * Double(pts.count - 1)
        let i = min(pts.count - 2, Int(floor(f)))
        let u = f - Double(i)
        let x = pts[i][0] + (pts[i + 1][0] - pts[i][0]) * u
        let y = pts[i][1] + (pts[i + 1][1] - pts[i][1]) * u
        return CGPoint(x: x, y: y)
    }
}

// MARK: - Native Metal Shader Pass

private struct BrandIntroUniforms {
    var lightTheme: Float
    var textP: Float
    var bloomP: Float
    var rippleR: Float
    var sweepX: Float
    var sweepAlpha: Float
    var calibrate: Float
    var hideFirstPetal: Float
    var stageAlpha: Float
    var pad0: Float = 0
    var pad1: Float = 0
    var pad2: Float = 0
}

private final class IntroClock {
    private var startTime: CFTimeInterval?

    func startIfNeeded(delay: Double = 0.0) {
        if startTime == nil {
            startTime = CACurrentMediaTime() + max(0.0, delay)
        }
    }

    var elapsed: Double {
        guard let startTime else { return 0.0 }
        return max(0.0, CACurrentMediaTime() - startTime)
    }
}

private final class BrandIntroMetalRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private var pipeline: MTLRenderPipelineState?
    private var strokesTex: MTLTexture?
    private var petalsTex: MTLTexture?
    private var fullTex: MTLTexture?
    private var strokeMapTex: MTLTexture?
    private var bloomMapTex: MTLTexture?

    private let skin: BrandIntroSkin
    private let clock: IntroClock
    private let startDelay: Double
    private let holdExtra: Double

    init?(mtkView: MTKView, skin: BrandIntroSkin, clock: IntroClock, startDelay: Double, holdExtra: Double) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            return nil
        }
        self.device = device
        self.commandQueue = queue
        self.skin = skin
        self.clock = clock
        self.startDelay = startDelay
        self.holdExtra = holdExtra
        super.init()

        mtkView.device = device
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        mtkView.isOpaque = false
        mtkView.backgroundColor = .clear
        mtkView.isPaused = false
        mtkView.enableSetNeedsDisplay = false
        mtkView.preferredFramesPerSecond = 60

        buildPipeline(for: mtkView)
        loadTextures()
        let texOK = strokesTex != nil && petalsTex != nil && fullTex != nil && strokeMapTex != nil && bloomMapTex != nil
        LaunchDiagnostics.log("[BrandIntro] skin=\(skin.rawValue) pipeline=\(pipeline != nil) texturesOK=\(texOK)")
        clock.startIfNeeded(delay: startDelay)
    }

    private func buildPipeline(for view: MTKView) {
        guard let library = device.makeDefaultLibrary(),
              let vert = library.makeFunction(name: "lilas_intro_vertex"),
              let frag = library.makeFunction(name: "lilas_intro_fragment") else {
            return
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vert
        desc.fragmentFunction = frag
        let att = desc.colorAttachments[0]!
        att.pixelFormat = view.colorPixelFormat
        att.isBlendingEnabled = true
        att.rgbBlendOperation = .add
        att.alphaBlendOperation = .add
        att.sourceRGBBlendFactor = .one
        att.destinationRGBBlendFactor = .oneMinusSourceAlpha
        att.sourceAlphaBlendFactor = .one
        att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline = try? device.makeRenderPipelineState(descriptor: desc)
    }

    private func loadTextures() {
        let prefix = skin.rawValue
        strokesTex = makePremultipliedTexture(device: device, named: "\(prefix)_strokes")
        petalsTex = makePremultipliedTexture(device: device, named: "\(prefix)_petals")
        fullTex = makePremultipliedTexture(device: device, named: "\(prefix)_full")
        strokeMapTex = makePremultipliedTexture(device: device, named: "map_stroke_time")
        bloomMapTex = makePremultipliedTexture(device: device, named: "map_petal_bloom")
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let cmd = commandQueue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else {
            return
        }

        if let pipeline,
           let strokesTex, let petalsTex, let fullTex, let strokeMapTex, let bloomMapTex {
            let t = IntroMath.canonicalTime(elapsed: clock.elapsed, holdExtra: holdExtra)
            let landT = IntroMath.landT
            let hideFirstPetal: Float = t < (landT + 0.16) ? 1.0 : 0.0
            let rippleR = Float(IntroMath.easeOutCubic(IntroMath.seg(t, landT - 0.02, 1.56)) * 1.26)
            let textP = Float(IntroMath.easeInOutCubic(IntroMath.seg(t, landT + 0.05, 1.54)))
            let bloomP = Float(IntroMath.easeOutCubic(IntroMath.seg(t, landT, 1.46)))
            let sweepX = Float(-0.5 + IntroMath.easeInOutCubic(IntroMath.seg(t, 1.44, 1.94)) * 1.9)
            let sweepAlpha = Float(sin(IntroMath.seg(t, 1.44, 1.94) * .pi) * 0.78)
            let calibrate = Float(IntroMath.seg(t, 1.56, 1.74))
            let outP = IntroMath.easeInOutCubic(IntroMath.seg(t, IntroMath.exitStartBase, IntroMath.baseDuration - 0.04))
            let stageAlpha = Float(1.0 - outP)

            var uniforms = BrandIntroUniforms(
                lightTheme: skin.isLight ? 1.0 : 0.0,
                textP: textP,
                bloomP: bloomP,
                rippleR: rippleR,
                sweepX: sweepX,
                sweepAlpha: sweepAlpha,
                calibrate: calibrate,
                hideFirstPetal: hideFirstPetal,
                stageAlpha: stageAlpha
            )

            enc.setRenderPipelineState(pipeline)
            enc.setFragmentTexture(strokesTex, index: 0)
            enc.setFragmentTexture(petalsTex, index: 1)
            enc.setFragmentTexture(fullTex, index: 2)
            enc.setFragmentTexture(strokeMapTex, index: 3)
            enc.setFragmentTexture(bloomMapTex, index: 4)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<BrandIntroUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }

        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}

private struct BrandIntroMetalView: UIViewRepresentable {
    let skin: BrandIntroSkin
    let clock: IntroClock
    let startDelay: Double
    let holdExtra: Double

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.isUserInteractionEnabled = false
        view.isOpaque = false
        view.backgroundColor = .clear
        view.autoResizeDrawable = true
        view.contentScaleFactor = UIScreen.main.scale
        if let renderer = BrandIntroMetalRenderer(
            mtkView: view,
            skin: skin,
            clock: clock,
            startDelay: startDelay,
            holdExtra: holdExtra
        ) {
            context.coordinator.renderer = renderer
            view.delegate = renderer
        } else {
            clock.startIfNeeded(delay: startDelay)
        }
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}

    static func dismantleUIView(_ uiView: MTKView, coordinator: Coordinator) {
        uiView.isPaused = true
        uiView.delegate = nil
        coordinator.renderer = nil
    }

    final class Coordinator {
        var renderer: BrandIntroMetalRenderer?
    }
}

// MARK: - Full-Screen Non-Skippable Brand Intro Overlay

/// Plays the full LilaS launch animation natively with Metal + Canvas.
/// Intentionally non-skippable as the LilaS signature.
struct LilaSBrandIntroView: View {
    let skin: BrandIntroSkin
    var startDelay: Double = 0.0
    var holdExtra: Double = 0.0
    let onFinished: () -> Void

    @State private var clock = IntroClock()
    @State private var didComplete = false
    @State private var fallingPetalImage: UIImage?
    @State private var miniFlowerImages: [String: UIImage] = [:]

    private let meta = BrandIntroMeta.shared

    private var totalDuration: Double {
        IntroMath.totalDuration(holdExtra: holdExtra)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
            let _ = timeline.date
            let rawT = clock.elapsed
            let t = IntroMath.canonicalTime(elapsed: rawT, holdExtra: holdExtra)
            let outP = IntroMath.easeInOutCubic(IntroMath.seg(t, IntroMath.exitStartBase, IntroMath.baseDuration - 0.04))
            let stageScale = 0.985 + 0.02 * IntroMath.easeOutCubic(IntroMath.seg(t, IntroMath.landT, 1.96)) + outP * 0.025
            let stageAlpha = 1.0 - outP
            let backdropAlpha = holdExtra > 0.0
                ? 1.0
                : (1.0 - IntroMath.easeInOutCubic(IntroMath.seg(t, 2.04, IntroMath.baseDuration)))

            GeometryReader { geo in
                let boxSide = min(geo.size.width * 0.90, geo.size.height * 0.78)
                ZStack {
                    skin.backdropColor
                        .opacity(backdropAlpha)
                        .ignoresSafeArea()

                    ZStack {
                        BrandIntroMetalView(skin: skin, clock: clock, startDelay: startDelay, holdExtra: holdExtra)
                        fxOverlayCanvas(elapsed: t, boxSide: boxSide)
                            .opacity(stageAlpha)
                    }
                    .frame(width: boxSide, height: boxSide)
                    .scaleEffect(stageScale)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .ignoresSafeArea()
            .allowsHitTesting(true) // Non-skippable LilaS signature: blocks stray taps until handoff completes.
            // Wait ~3 display frames (0.06s) after both Metal and Canvas reach alpha 0.0 before dismounting.
            .onChange(of: rawT >= totalDuration + 0.06) { _, finished in
                guard finished, !didComplete else { return }
                didComplete = true
                onFinished()
            }
        }
        .onAppear {
            preloadFXSprites()
            // Hard fallback in case Metal cannot initialize in headless/test environment
            DispatchQueue.main.asyncAfter(deadline: .now() + startDelay + totalDuration + 1.8) {
                guard !didComplete else { return }
                didComplete = true
                onFinished()
            }
        }
    }

    private func preloadFXSprites() {
        let prefix = skin.rawValue
        fallingPetalImage = loadBrandUIImage(named: "\(prefix)_falling_petal")
        var minis: [String: UIImage] = [:]
        for name in ["mini1", "mini2", "mini3"] {
            if let img = loadBrandUIImage(named: "\(prefix)_\(name)") {
                minis[name] = img
            }
        }
        miniFlowerImages = minis
    }

    @ViewBuilder
    private func fxOverlayCanvas(elapsed t: Double, boxSide: CGFloat) -> some View {
        Canvas { context, size in
            guard let meta else { return }
            let unit = size.width / CGFloat(meta.canvas) // converts 1024-space -> view pt
            let isLight = skin.isLight
            let landT = IntroMath.landT
            let fallP = IntroMath.seg(t, 0.0, landT)
            let textP = IntroMath.easeInOutCubic(IntroMath.seg(t, landT + 0.05, 1.54))
            let calibrate = IntroMath.seg(t, 1.56, 1.74)

            // 1. Falling Petal with aerodynamic sway & soft landing handoff
            if let fpImg = fallingPetalImage, t <= landT + 0.24 {
                let fp = meta.fallingPetal
                let p = IntroMath.easeOutCubic(fallP)
                let tx = CGFloat(fp.cx) * unit
                let ty = CGFloat(fp.cy) * unit
                let sx = tx + 160.0 * unit
                let sy = ty - 310.0 * unit
                let sway = CGFloat(sin(fallP * .pi * 1.65) * 36.0 * (1.0 - p)) * unit
                let curX = sx + (tx - sx) * CGFloat(p) + sway
                let curY = sy + (ty - sy) * CGFloat(p)
                let rot = (1.0 - p) * 1.18 + sin(fallP * .pi) * 0.24 * (1.0 - p)
                let sc = CGFloat(0.70 + 0.30 * p)
                let alpha = IntroMath.seg(t, 0.0, 0.14) * (1.0 - IntroMath.seg(t, landT + 0.10, landT + 0.24))

                if alpha > 0.005 {
                    let resolved = context.resolve(Image(uiImage: fpImg))
                    var c = context
                    c.opacity = alpha
                    c.translateBy(x: curX, y: curY)
                    c.rotate(by: .radians(rot))
                    c.scaleBy(x: sc, y: sc)
                    let rect = CGRect(
                        x: -CGFloat(fp.w) * unit * 0.5,
                        y: -CGFloat(fp.h) * unit * 0.5,
                        width: CGFloat(fp.w) * unit,
                        height: CGFloat(fp.h) * unit
                    )
                    c.draw(resolved, in: rect)
                }
            }

            // 2. Dual Silver-Lilac Ripples + Soft Heart Pulse on Touch
            let ripP = IntroMath.seg(t, landT - 0.02, landT + 0.58)
            if ripP > 0 && ripP < 1 {
                let hx = CGFloat(meta.mainFlowerCenter.x) * unit
                let hy = CGFloat(meta.mainFlowerCenter.y) * unit
                let pulseA = sin(IntroMath.seg(t, landT - 0.02, landT + 0.34) * .pi) * (isLight ? 0.22 : 0.34)
                if pulseA > 0.005 {
                    let radius = 90.0 * unit
                    let center = CGPoint(x: hx, y: hy)
                    let grad = Gradient(colors: [
                        isLight
                            ? Color(red: 155 / 255, green: 118 / 255, blue: 240 / 255, opacity: pulseA)
                            : Color(red: 225 / 255, green: 206 / 255, blue: 255 / 255, opacity: pulseA),
                        Color(red: 155 / 255, green: 118 / 255, blue: 240 / 255, opacity: 0)
                    ])
                    let circle = Path(ellipseIn: CGRect(x: hx - radius, y: hy - radius, width: radius * 2, height: radius * 2))
                    context.fill(circle, with: .radialGradient(grad, center: center, startRadius: 2 * unit, endRadius: radius))
                }

                for ring in 0..<2 {
                    let rp = IntroMath.clamp01((ripP - Double(ring) * 0.12) / 0.88)
                    if rp <= 0 { continue }
                    let rr = CGFloat(20.0 + IntroMath.easeOutCubic(rp) * (ring == 0 ? 275.0 : 190.0)) * unit
                    let ra = pow(1.0 - rp, 1.8) * (ring == 0 ? 0.62 : 0.40)
                    let lw = CGFloat(ring == 0 ? 2.4 * (1.0 - rp * 0.5) : 1.4) * unit
                    let color = isLight
                        ? Color(red: 138 / 255, green: 98 / 255, blue: 232 / 255, opacity: ra)
                        : Color(red: 228 / 255, green: 210 / 255, blue: 255 / 255, opacity: ra)
                    let path = Path(ellipseIn: CGRect(x: hx - rr, y: hy - rr, width: rr * 2, height: rr * 2))
                    context.stroke(path, with: .color(color), lineWidth: lw)
                }
            }

            // 3. Calligraphy Pen Spark
            if t >= landT + 0.08 && t <= 1.56 {
                let pt = IntroMath.samplePath(meta.textPenPath, progress: textP)
                let fade = sin(IntroMath.seg(t, landT + 0.08, 1.56) * .pi)
                let alpha = fade * 0.85
                if alpha > 0.01 {
                    let px = pt.x * unit
                    let py = pt.y * unit
                    let radius = 11.0 * unit
                    let glowR = radius * 2.5
                    let center = CGPoint(x: px, y: py)
                    let stops: [Gradient.Stop] = isLight
                        ? [
                            .init(color: Color(red: 130 / 255, green: 86 / 255, blue: 230 / 255, opacity: 0.92), location: 0),
                            .init(color: Color(red: 176 / 255, green: 134 / 255, blue: 248 / 255, opacity: 0.36), location: 0.4),
                            .init(color: Color(red: 176 / 255, green: 134 / 255, blue: 248 / 255, opacity: 0), location: 1.0),
                        ]
                        : [
                            .init(color: .white, location: 0),
                            .init(color: Color(red: 218 / 255, green: 196 / 255, blue: 255 / 255, opacity: 0.70), location: 0.28),
                            .init(color: Color(red: 145 / 255, green: 104 / 255, blue: 245 / 255, opacity: 0.22), location: 0.62),
                            .init(color: Color(red: 145 / 255, green: 104 / 255, blue: 245 / 255, opacity: 0), location: 1.0),
                        ]
                    var c = context
                    c.opacity = alpha
                    let halo = Path(ellipseIn: CGRect(x: px - glowR, y: py - glowR, width: glowR * 2, height: glowR * 2))
                    c.fill(halo, with: .radialGradient(Gradient(stops: stops), center: center, startRadius: 0, endRadius: glowR))

                    let starColor = isLight
                        ? Color(red: 140 / 255, green: 96 / 255, blue: 236 / 255, opacity: 0.82)
                        : Color(white: 1.0, opacity: 0.96)
                    for k in 0..<2 {
                        var sc = c
                        sc.translateBy(x: px, y: py)
                        sc.rotate(by: .radians(Double(k) * .pi * 0.5))
                        let rx = radius * 1.4
                        let ry = radius * 0.16
                        let ray = Path(ellipseIn: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
                        sc.fill(ray, with: .color(starColor))
                    }
                }
            }

            // 4. Three 2K Mini Flowers Blooming with easeOutBack
            let overlayWeight = 1.0 - calibrate
            if overlayWeight > 0.005 {
                let starts = [1.20, 1.30, 1.38]
                for (idx, mf) in meta.miniFlowers.enumerated() where idx < starts.count {
                    let p = IntroMath.seg(t, starts[idx], starts[idx] + 0.34)
                    if p <= 0.001 { continue }
                    guard let img = miniFlowerImages[mf.name] else { continue }
                    let sc = CGFloat(max(0.01, IntroMath.easeOutBack(p)))
                    let rot = (1.0 - IntroMath.easeOutCubic(p)) * (-0.75)
                    let resolved = context.resolve(Image(uiImage: img))
                    // 2K sprites are 2x of 1024-space (img.size.width / 2 in 1024-space)
                    let drawW = (img.size.width * 0.5) * unit
                    let drawH = (img.size.height * 0.5) * unit
                    var c = context
                    c.opacity = IntroMath.clamp01(p * 1.8) * overlayWeight
                    c.translateBy(x: CGFloat(mf.cx) * unit, y: CGFloat(mf.cy) * unit)
                    c.rotate(by: .radians(rot))
                    c.scaleBy(x: sc, y: sc)
                    c.draw(resolved, in: CGRect(x: -drawW * 0.5, y: -drawH * 0.5, width: drawW, height: drawH))
                }
            }

            // 5. Exit Floating Petals Drift
            if t > IntroMath.exitStartBase, let fpImg = fallingPetalImage {
                let outP = IntroMath.easeInOutCubic(IntroMath.seg(t, IntroMath.exitStartBase, IntroMath.baseDuration))
                let fp = meta.fallingPetal
                let resolved = context.resolve(Image(uiImage: fpImg))
                let drifters: [(x: Double, y: Double, dx: Double, dy: Double, r: Double, s: CGFloat)] = [
                    (340, 400, 250, -170, 0.9, 0.60),
                    (520, 580, 220, -135, -1.1, 0.42),
                    (760, 620, 185, -195, 1.4, 0.34),
                ]
                let alpha = sin(outP * .pi) * 0.56
                if alpha > 0.005 {
                    for d in drifters {
                        var c = context
                        c.opacity = alpha
                        c.translateBy(x: CGFloat(d.x + d.dx * outP) * unit, y: CGFloat(d.y + d.dy * outP) * unit)
                        c.rotate(by: .radians(d.r * outP))
                        c.scaleBy(x: d.s, y: d.s)
                        let rect = CGRect(
                            x: -CGFloat(fp.w) * unit * 0.5,
                            y: -CGFloat(fp.h) * unit * 0.5,
                            width: CGFloat(fp.w) * unit,
                            height: CGFloat(fp.h) * unit
                        )
                        c.draw(resolved, in: rect)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}
