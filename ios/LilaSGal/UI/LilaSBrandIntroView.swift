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

// MARK: - Metadata & Off-Main-Thread Texture Cache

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

private struct DecodedTextureBytes {
    let width: Int
    let height: Int
    let bytesPerRow: Int
    let pixels: [UInt8]
}

private func decodePremultipliedRGBA8(named name: String) -> DecodedTextureBytes? {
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
    // [Neon 20261216] Decode explicitly into sRGB so Metal texture output matches UIKit UIImageView
    // snapshot color management 1:1 on Display-P3 iPhones without a swap tint shift.
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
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
    return DecodedTextureBytes(width: width, height: height, bytesPerRow: bytesPerRow, pixels: pixels)
}

private func uploadTexture(device: MTLDevice, from raw: DecodedTextureBytes) -> MTLTexture? {
    let desc = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .rgba8Unorm,
        width: raw.width,
        height: raw.height,
        mipmapped: false
    )
    desc.usage = [.shaderRead]
    guard let tex = device.makeTexture(descriptor: desc) else { return nil }
    raw.pixels.withUnsafeBytes { buf in
        guard let base = buf.baseAddress else { return }
        tex.replace(
            region: MTLRegionMake2D(0, 0, raw.width, raw.height),
            mipmapLevel: 0,
            withBytes: base,
            bytesPerRow: raw.bytesPerRow
        )
    }
    return tex
}

private final class PreparedBrandIntroAssets {
    let strokesTex: MTLTexture
    let petalsTex: MTLTexture
    let fullTex: MTLTexture
    let strokeMapTex: MTLTexture
    let bloomMapTex: MTLTexture
    let fallingPetalImage: UIImage?
    let miniFlowerImages: [String: UIImage]

    init(
        strokesTex: MTLTexture,
        petalsTex: MTLTexture,
        fullTex: MTLTexture,
        strokeMapTex: MTLTexture,
        bloomMapTex: MTLTexture,
        fallingPetalImage: UIImage?,
        miniFlowerImages: [String: UIImage]
    ) {
        self.strokesTex = strokesTex
        self.petalsTex = petalsTex
        self.fullTex = fullTex
        self.strokeMapTex = strokeMapTex
        self.bloomMapTex = bloomMapTex
        self.fallingPetalImage = fallingPetalImage
        self.miniFlowerImages = miniFlowerImages
    }
}

/// Async off-main-thread decoder and in-memory GPU texture cache for LilaS brand skins.
/// Prevents the 1.5–2.7s main-thread PNG decode stall that previously ate the opening falling petal
/// and caused early-timeout dismount flashes.
final class BrandIntroAssetCache {
    static let shared = BrandIntroAssetCache()

    private let lock = NSLock()
    private var prepared: [BrandIntroSkin: PreparedBrandIntroAssets] = [:]
    private var sharedStrokeMap: MTLTexture?
    private var sharedBloomMap: MTLTexture?
    private var inFlight: [BrandIntroSkin: [(PreparedBrandIntroAssets?) -> Void]] = [:]

    private init() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.evictAll()
        }
    }

    func evictAll() {
        lock.lock()
        prepared.removeAll()
        sharedStrokeMap = nil
        sharedBloomMap = nil
        lock.unlock()
    }

    func evictExcept(skin: BrandIntroSkin?) {
        lock.lock()
        if let skin, let keep = prepared[skin] {
            prepared = [skin: keep]
        } else {
            prepared.removeAll()
            sharedStrokeMap = nil
            sharedBloomMap = nil
        }
        lock.unlock()
    }

    fileprivate func cached(for skin: BrandIntroSkin) -> PreparedBrandIntroAssets? {
        lock.lock()
        defer { lock.unlock() }
        return prepared[skin]
    }

    func prewarm(skin: BrandIntroSkin) {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        load(skin: skin, device: device) { _ in }
    }

    fileprivate func load(
        skin: BrandIntroSkin,
        device: MTLDevice,
        completion: @escaping (PreparedBrandIntroAssets?) -> Void
    ) {
        lock.lock()
        if let existing = prepared[skin] {
            lock.unlock()
            DispatchQueue.main.async { completion(existing) }
            return
        }
        if inFlight[skin] != nil {
            inFlight[skin]?.append(completion)
            lock.unlock()
            return
        }
        inFlight[skin] = [completion]
        let existingStrokeMap = sharedStrokeMap
        let existingBloomMap = sharedBloomMap
        lock.unlock()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let prefix = skin.rawValue
            let strokesTex: MTLTexture? = {
                guard let raw = decodePremultipliedRGBA8(named: "\(prefix)_strokes") else { return nil }
                return uploadTexture(device: device, from: raw)
            }()
            let petalsTex: MTLTexture? = {
                guard let raw = decodePremultipliedRGBA8(named: "\(prefix)_petals") else { return nil }
                return uploadTexture(device: device, from: raw)
            }()
            let fullTex: MTLTexture? = {
                guard let raw = decodePremultipliedRGBA8(named: "\(prefix)_full") else { return nil }
                return uploadTexture(device: device, from: raw)
            }()

            let strokeMapTex: MTLTexture?
            if let existingStrokeMap {
                strokeMapTex = existingStrokeMap
            } else if let smBytes = decodePremultipliedRGBA8(named: "map_stroke_time") {
                strokeMapTex = uploadTexture(device: device, from: smBytes)
            } else {
                strokeMapTex = nil
            }

            let bloomMapTex: MTLTexture?
            if let existingBloomMap {
                bloomMapTex = existingBloomMap
            } else if let bmBytes = decodePremultipliedRGBA8(named: "map_petal_bloom") {
                bloomMapTex = uploadTexture(device: device, from: bmBytes)
            } else {
                bloomMapTex = nil
            }

            guard let strokesTex,
                  let petalsTex,
                  let fullTex,
                  let strokeMapTex,
                  let bloomMapTex else {
                self.finishLoad(skin: skin, assets: nil)
                return
            }

            let fallingPetal = loadBrandUIImage(named: "\(prefix)_falling_petal")
            var minis: [String: UIImage] = [:]
            for name in ["mini1", "mini2", "mini3"] {
                if let img = loadBrandUIImage(named: "\(prefix)_\(name)") {
                    minis[name] = img
                }
            }

            let bundle = PreparedBrandIntroAssets(
                strokesTex: strokesTex,
                petalsTex: petalsTex,
                fullTex: fullTex,
                strokeMapTex: strokeMapTex,
                bloomMapTex: bloomMapTex,
                fallingPetalImage: fallingPetal,
                miniFlowerImages: minis
            )

            self.lock.lock()
            self.sharedStrokeMap = strokeMapTex
            self.sharedBloomMap = bloomMapTex
            self.prepared[skin] = bundle
            self.lock.unlock()

            self.finishLoad(skin: skin, assets: bundle)
        }
    }

    private func finishLoad(skin: BrandIntroSkin, assets: PreparedBrandIntroAssets?) {
        lock.lock()
        let callbacks = inFlight.removeValue(forKey: skin) ?? []
        lock.unlock()
        DispatchQueue.main.async {
            for cb in callbacks {
                cb(assets)
            }
        }
    }
}


// MARK: - Timing Helpers (1:1 with Scheme C HD Director + Single-Layer Exit)

private enum IntroMath {
    static let landT: Double = 0.62
    static let exitStartBase: Double = 1.94
    static let exitFadeDuration: Double = 0.42
    static let exitEndBase: Double = exitStartBase + exitFadeDuration
    static let previewCurtainInDuration: Double = 0.16

    static func exitStartElapsed(holdExtra: Double) -> Double {
        exitStartBase + max(0.0, holdExtra)
    }

    /// Maps wall playback time into canonical animation time (`0 ..< 2.36`),
    /// inserting an optional crisp peak-clarity hold at `t = 1.94` for Settings preview.
    static func canonicalTime(elapsed raw: Double, holdExtra: Double) -> Double {
        let h = max(0.0, holdExtra)
        if h <= 0.001 || raw <= exitStartBase {
            return min(exitEndBase, max(0.0, raw))
        }
        if raw <= exitStartBase + h {
            return exitStartBase
        }
        return min(exitEndBase, raw - h)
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

// MARK: - Unified Synchronization State (Metal + SwiftUI Canvas Share One Clock)

private final class IntroPlaybackSync {
    private let lock = NSLock()
    private let isPreview: Bool
    private var curtainStart: CFTimeInterval?
    private var playStart: CFTimeInterval?
    private var frozenRawElapsed: Double?
    private var readyAssets: PreparedBrandIntroAssets?

    init(isPreview: Bool) {
        self.isPreview = isPreview
    }

    func markViewMounted() {
        lock.lock()
        if isPreview && curtainStart == nil {
            curtainStart = CACurrentMediaTime()
        }
        lock.unlock()
    }

    func setAssetsReady(_ assets: PreparedBrandIntroAssets) {
        lock.lock()
        readyAssets = assets
        lock.unlock()
    }

    func clearAssets() {
        lock.lock()
        readyAssets = nil
        lock.unlock()
    }

    /// Called by `MTKView.draw(in:)` once textures are loaded and the drawable has valid size.
    /// Ensures the animation clock NEVER begins during launch-screen fade or texture decoding,
    /// guaranteeing frame 0 always displays the opening falling leaf/petal.
    func startPlaybackIfReady(now: CFTimeInterval) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard readyAssets != nil else { return false }
        if isPreview {
            let cs = curtainStart ?? now
            if now - cs < IntroMath.previewCurtainInDuration {
                return false
            }
        }
        if playStart == nil {
            // Brief 40ms breath after first ready vsync so frame 0 starts completely settled
            playStart = now + 0.04
        }
        return true
    }

    /// [小染 20261216] Freezes the playback clock on the final logo frame so the exit can be a
    /// single CoreAnimation opacity fade of the whole stage container (root fix for end flash).
    func freezeNow(now: CFTimeInterval) {
        lock.lock()
        let ps = playStart
        let existing = frozenRawElapsed
        if existing == nil {
            frozenRawElapsed = ps.map { max(0.0, now - $0) } ?? 0.0
        }
        lock.unlock()
    }

    func snapshot(now: CFTimeInterval) -> (
        hasStarted: Bool,
        rawElapsed: Double,
        fallingPetalImage: UIImage?,
        miniFlowerImages: [String: UIImage]
    ) {
        lock.lock()
        let ps = playStart
        let frozen = frozenRawElapsed
        let assets = readyAssets
        lock.unlock()

        if let ps {
            var elapsed = max(0.0, now - ps)
            if let frozen {
                elapsed = min(elapsed, frozen)
            }
            return (
                true,
                elapsed,
                assets?.fallingPetalImage,
                assets?.miniFlowerImages ?? [:]
            )
        }
        return (
            false,
            0.0,
            assets?.fallingPetalImage,
            assets?.miniFlowerImages ?? [:]
        )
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
}

private final class BrandIntroMetalRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private var pipeline: MTLRenderPipelineState?
    private var assets: PreparedBrandIntroAssets?

    private let skin: BrandIntroSkin
    private let sync: IntroPlaybackSync
    private let holdExtra: Double

    init?(
        mtkView: MTKView,
        skin: BrandIntroSkin,
        sync: IntroPlaybackSync,
        holdExtra: Double
    ) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            return nil
        }
        self.device = device
        self.commandQueue = queue
        self.skin = skin
        self.sync = sync
        self.holdExtra = holdExtra
        super.init()

        mtkView.device = device
        mtkView.colorPixelFormat = .bgra8Unorm
        (mtkView.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        mtkView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        mtkView.isOpaque = false
        mtkView.backgroundColor = .clear
        mtkView.isPaused = false
        mtkView.enableSetNeedsDisplay = false
        mtkView.preferredFramesPerSecond = 120

        buildPipeline(for: mtkView)

        if let cached = BrandIntroAssetCache.shared.cached(for: skin) {
            self.assets = cached
            self.sync.setAssetsReady(cached)
        } else {
            BrandIntroAssetCache.shared.load(skin: skin, device: device) { [weak self] loaded in
                guard let self, let loaded else { return }
                self.assets = loaded
                self.sync.setAssetsReady(loaded)
                LaunchDiagnostics.log("[BrandIntro] async assets ready skin=\(self.skin.rawValue) hasLeaf=\(loaded.fallingPetalImage != nil)")
            }
        }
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

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard view.drawableSize.width > 0, view.drawableSize.height > 0,
              let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let cmd = commandQueue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else {
            return
        }

        let now = CACurrentMediaTime()
        if let pipeline, let assets, sync.startPlaybackIfReady(now: now) {
            let snap = sync.snapshot(now: now)
            let t = IntroMath.canonicalTime(elapsed: snap.rawElapsed, holdExtra: holdExtra)

            let landT = IntroMath.landT
            let hideFirstPetal: Float = t < (landT + 0.16) ? 1.0 : 0.0
            let rippleR = Float(IntroMath.easeOutCubic(IntroMath.seg(t, landT - 0.02, 1.56)) * 1.26)
            let textP = Float(IntroMath.easeInOutCubic(IntroMath.seg(t, landT + 0.05, 1.54)))
            let bloomP = Float(IntroMath.easeOutCubic(IntroMath.seg(t, landT, 1.46)))
            // [Neon 20261216] Gentle wide sweep finishing at t = 1.90s (before exitStartBase = 1.94s)
            // plus smooth cubic calibrate so petals never spike white in 2-3 frames.
            let sweepP = IntroMath.seg(t, 1.28, 1.90)
            let sweepX = Float(-0.55 + sweepP * 1.95)
            let sweepAlpha = Float(sin(sweepP * .pi) * 0.36)
            let calibrate = Float(IntroMath.easeInOutCubic(IntroMath.seg(t, 1.54, 1.78)))

            var uniforms = BrandIntroUniforms(
                lightTheme: skin.isLight ? 1.0 : 0.0,
                textP: textP,
                bloomP: bloomP,
                rippleR: rippleR,
                sweepX: sweepX,
                sweepAlpha: sweepAlpha,
                calibrate: calibrate,
                hideFirstPetal: hideFirstPetal
            )

            enc.setRenderPipelineState(pipeline)
            enc.setFragmentTexture(assets.strokesTex, index: 0)
            enc.setFragmentTexture(assets.petalsTex, index: 1)
            enc.setFragmentTexture(assets.fullTex, index: 2)
            enc.setFragmentTexture(assets.strokeMapTex, index: 3)
            enc.setFragmentTexture(assets.bloomMapTex, index: 4)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<BrandIntroUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }

        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}

// MARK: - Single-Container UIKit Stage (Root-Fix for End-of-Intro Flash)

/// [小染 20261216] Root fix for the end-of-intro flash.
/// The whole intro (solid backdrop + Metal logo + SwiftUI FX Canvas) lives inside ONE UIKit view.
/// The exit is a single CoreAnimation opacity fade of that container after the animation clock is
/// frozen on the final logo frame. There is no `if/else` swap, no solid-colour curtain and no
/// Metal teardown while visible, so no frame can flash at the handoff to the library.
@MainActor
private final class BrandIntroRootView: UIView {
    var onWindowChange: (() -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { onWindowChange?() }
    }
}

@MainActor
private final class BrandIntroStageViewController: UIViewController {
    let skin: BrandIntroSkin
    let isPreview: Bool
    let holdExtra: Double
    var onFinished: (() -> Void)?

    private let sync: IntroPlaybackSync
    private let backdropView = UIView()
    // [Neon 20261216] Shared square stage container hosting MTKView, SwiftUI FX overlay, and the
    // final UIImageView snapshot with identical bounds/center/transform (zero Safe-Area drift).
    private let stageContainerView = UIView()
    private var mtkView: MTKView?
    private var renderer: BrandIntroMetalRenderer?
    private var fxHosting: UIHostingController<BrandIntroFXView>?
    private var snapshotView: UIImageView?
    private var finalSnapshotImage: UIImage?
    private var displayLink: CADisplayLink?
    private var didActivate = false
    private var didBeginExit = false
    private var didFinish = false
    private var watchdog: DispatchWorkItem?

    init(skin: BrandIntroSkin, isPreview: Bool, holdExtra: Double) {
        self.skin = skin
        self.isPreview = isPreview
        self.holdExtra = holdExtra
        self.sync = IntroPlaybackSync(isPreview: isPreview)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = BrandIntroRootView()
        root.backgroundColor = .clear
        root.isOpaque = false
        root.clipsToBounds = true
        root.onWindowChange = { [weak self] in self?.activateIfNeeded() }
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        backdropView.backgroundColor = skin.isLight ? .white : .black
        backdropView.isUserInteractionEnabled = false
        backdropView.alpha = isPreview ? 0 : 1
        view.addSubview(backdropView)

        stageContainerView.backgroundColor = .clear
        stageContainerView.isOpaque = false
        stageContainerView.clipsToBounds = false
        stageContainerView.isUserInteractionEnabled = false
        stageContainerView.transform = CGAffineTransform(scaleX: 0.985, y: 0.985)
        view.addSubview(stageContainerView)

        let mtk = MTKView()
        mtk.isUserInteractionEnabled = false
        mtk.isOpaque = false
        mtk.backgroundColor = .clear
        mtk.autoResizeDrawable = true
        mtk.contentScaleFactor = UIScreen.main.scale
        mtk.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if let r = BrandIntroMetalRenderer(mtkView: mtk, skin: skin, sync: sync, holdExtra: holdExtra) {
            renderer = r
            mtk.delegate = r
        }
        stageContainerView.addSubview(mtk)
        mtkView = mtk

        let hosting = UIHostingController(rootView: BrandIntroFXView(skin: skin, sync: sync, holdExtra: holdExtra))
        // [Neon 20261216] Disable UIHostingController safe-area insets so SwiftUI FX Canvas aligns
        // to 0.0pt with MTKView (fixes ~12.5pt Dynamic Island offset & double mini-flower ghosting).
        hosting.safeAreaRegions = []
        hosting.view.backgroundColor = .clear
        hosting.view.isOpaque = false
        hosting.view.clipsToBounds = false
        hosting.view.isUserInteractionEnabled = false
        hosting.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addChild(hosting)
        stageContainerView.addSubview(hosting.view)
        hosting.didMove(toParent: self)
        fxHosting = hosting

        // [小染 20261216] Pre-decode the final full-artwork image off the main thread so the
        // exit can swap to a static snapshot instantly (no synchronous PNG decode at handoff).
        let skinRaw = skin.rawValue
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let image = loadBrandUIImage(named: "\(skinRaw)_full")?.preparingForDisplay()
            DispatchQueue.main.async { self?.finalSnapshotImage = image }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if didActivate {
            // [小染 20261216] Returning from background: restart the tick link if viewWillDisappear stopped it.
            if !didBeginExit, !didFinish, displayLink == nil { startDisplayLink() }
        } else {
            activateIfNeeded()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        displayLink?.invalidate()
        displayLink = nil
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.bounds
        backdropView.frame = bounds
        let side = min(bounds.width * 0.90, bounds.height * 0.78)
        // [Neon 20261216] Update bounds + center (never frame) on stageContainerView because tick()
        // applies a non-identity scale transform; children inherit exact square bounds with zero drift.
        stageContainerView.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        stageContainerView.center = CGPoint(x: bounds.midX, y: bounds.midY)
        mtkView?.frame = stageContainerView.bounds
        fxHosting?.view.frame = stageContainerView.bounds
        snapshotView?.frame = stageContainerView.bounds
    }

    private func activateIfNeeded() {
        guard !didActivate, view.window != nil else { return }
        didActivate = true
        sync.markViewMounted()
        if isPreview {
            UIView.animate(withDuration: IntroMath.previewCurtainInDuration, delay: 0, options: [.curveEaseOut]) {
                self.backdropView.alpha = 1
            }
        }
        startDisplayLink()
        // Safety watchdog ONLY if Metal / assets never initialize at all.
        let work = DispatchWorkItem { [weak self] in
            self?.beginExit()
        }
        watchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0, execute: work)
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func tick() {
        guard !didBeginExit else { return }
        let now = CACurrentMediaTime()
        let snap = sync.snapshot(now: now)
        guard snap.hasStarted else { return }
        let t = IntroMath.canonicalTime(elapsed: snap.rawElapsed, holdExtra: holdExtra)
        let exitOutP = IntroMath.easeInOutCubic(IntroMath.seg(t, IntroMath.exitStartBase, IntroMath.exitEndBase))
        let scale = 0.985
            + 0.02 * IntroMath.easeOutCubic(IntroMath.seg(t, IntroMath.landT, 1.96))
            + exitOutP * 0.025
        stageContainerView.transform = CGAffineTransform(scaleX: scale, y: scale)
        if snap.rawElapsed >= IntroMath.exitStartElapsed(holdExtra: holdExtra) {
            beginExit()
        }
    }

    private func beginExit() {
        guard !didBeginExit, !didFinish else { return }
        didBeginExit = true
        watchdog?.cancel()
        watchdog = nil
        displayLink?.invalidate()
        displayLink = nil
        sync.freezeNow(now: CACurrentMediaTime())
        // [小染 20261216] 真机 60fps 录屏里退场段亮度完全单调平滑（无异常帧），说明残留的闪只可能
        // 是 120Hz ProMotion 单帧或 CAMetalLayer 在淡出期间的合成问题。这里在退场瞬间把整个舞台
        // 换成一张静态的最终 logo 快照（与 t=1.94 的 Metal 输出同图同尺寸同缩放），并隐藏
        // MTKView / SwiftUI FX；淡出阶段只剩纯 UIKit 的 backdrop + UIImageView，不再有 Metal 层参与。
        installFinalSnapshot()
        mtkView?.isPaused = true
        mtkView?.isHidden = true
        fxHosting?.view.isHidden = true
        UIView.animate(
            withDuration: IntroMath.exitFadeDuration,
            delay: 0,
            options: [.curveEaseInOut]
        ) {
            self.view.alpha = 0
        } completion: { _ in
            Task { @MainActor in
                self.finishOnce()
            }
        }
    }

    /// Builds a static snapshot of the final logo frame (t = 1.94s) inside `stageContainerView`
    /// so it inherits the exact same bounds, center, and scale transform as `MTKView`.
    private func installFinalSnapshot() {
        guard snapshotView == nil else { return }
        let image = finalSnapshotImage ?? loadBrandUIImage(named: "\(skin.rawValue)_full")?.preparingForDisplay()
        guard let image else { return }
        let exitT = IntroMath.exitStartBase
        let exitOutP = IntroMath.easeInOutCubic(IntroMath.seg(exitT, IntroMath.exitStartBase, IntroMath.exitEndBase))
        let scale = 0.985
            + 0.02 * IntroMath.easeOutCubic(IntroMath.seg(exitT, IntroMath.landT, 1.96))
            + exitOutP * 0.025
        stageContainerView.transform = CGAffineTransform(scaleX: scale, y: scale)
        let iv = UIImageView(image: image)
        iv.contentMode = .scaleAspectFit
        iv.isUserInteractionEnabled = false
        iv.backgroundColor = .clear
        iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        iv.frame = stageContainerView.bounds
        stageContainerView.addSubview(iv)
        snapshotView = iv
    }

    private func finishOnce() {
        guard !didFinish else { return }
        didFinish = true
        mtkView?.delegate = nil
        mtkView?.isPaused = true
        mtkView?.removeFromSuperview()
        mtkView = nil
        renderer = nil
        fxHosting?.willMove(toParent: nil)
        fxHosting?.view.removeFromSuperview()
        fxHosting?.removeFromParent()
        fxHosting = nil
        snapshotView?.image = nil
        snapshotView?.removeFromSuperview()
        snapshotView = nil
        finalSnapshotImage = nil
        sync.clearAssets()
        if !isPreview {
            BrandIntroAssetCache.shared.evictAll()
        }
        backdropView.isHidden = true
        // [小染 20261216] Hide the container instead of letting SwiftUI remove the intro from the
        // root ZStack: toggling the overlay out re-evaluates the hierarchy over the Liquid Glass /
        // blur LibraryView and can flash one frame on real ProMotion devices.
        view.isHidden = true
        view.isUserInteractionEnabled = false
        onFinished?()
    }

    deinit {
        displayLink?.invalidate()
        watchdog?.cancel()
    }
}

private struct BrandIntroStageRepresentable: UIViewControllerRepresentable {
    let skin: BrandIntroSkin
    let isPreview: Bool
    let holdExtra: Double
    let onFinished: () -> Void

    func makeUIViewController(context: Context) -> BrandIntroStageViewController {
        let vc = BrandIntroStageViewController(skin: skin, isPreview: isPreview, holdExtra: holdExtra)
        vc.onFinished = onFinished
        return vc
    }

    func updateUIViewController(_ uiViewController: BrandIntroStageViewController, context: Context) {
        uiViewController.onFinished = onFinished
    }
}

// MARK: - SwiftUI FX Overlay (Falling Petal / Ripples / Mini Flowers / Exit Petals)

private struct BrandIntroFXView: View {
    let skin: BrandIntroSkin
    let sync: IntroPlaybackSync
    let holdExtra: Double
    private let meta = BrandIntroMeta.shared

    var body: some View {
        TimelineView(.animation) { timeline in
            let _ = timeline.date
            let now = CACurrentMediaTime()
            let snap = sync.snapshot(now: now)
            let t = snap.hasStarted ? IntroMath.canonicalTime(elapsed: snap.rawElapsed, holdExtra: holdExtra) : 0.0
            // [Neon 20261216] Hosted directly inside stageContainerView (square bounds, safeAreaRegions=[]),
            // so Canvas fills 100% of the exact same coordinate space & scale transform as MTKView.
            ZStack {
                if snap.hasStarted {
                    fxOverlayCanvas(
                        elapsed: t,
                        fallingPetalImage: snap.fallingPetalImage,
                        miniFlowerImages: snap.miniFlowerImages
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func fxOverlayCanvas(
        elapsed t: Double,
        fallingPetalImage: UIImage?,
        miniFlowerImages: [String: UIImage]
    ) -> some View {
        Canvas { context, size in
            guard let meta else { return }
            let unit = size.width / CGFloat(meta.canvas) // converts 1024-space -> view pt
            let isLight = skin.isLight
            let landT = IntroMath.landT
            let fallP = IntroMath.seg(t, 0.0, landT)
            let textP = IntroMath.easeInOutCubic(IntroMath.seg(t, landT + 0.05, 1.54))
            let calibrate = IntroMath.easeInOutCubic(IntroMath.seg(t, 1.54, 1.78))

            // 1. Falling Leaf / Petal with aerodynamic sway & soft landing handoff (t = 0.00..0.86)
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
                let outP = IntroMath.easeInOutCubic(IntroMath.seg(t, IntroMath.exitStartBase, IntroMath.exitEndBase))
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

// MARK: - Zero-Modal Direct KeyWindow Preview Presenter (For Settings → LilaS)

/// Attaches the full, uncut LilaS animation directly as a subview of the active `keyWindow`
/// without UIKit modal `present`/`dismiss` (avoiding `.sheet` vibrancy/dimming snaps on iOS 26).
@MainActor
enum BrandIntroPreviewPresenter {
    private static var activeHosting: UIHostingController<LilaSBrandIntroView>?

    static func present(skin: BrandIntroSkin) {
        guard activeHosting == nil else { return }
        guard let window = activeKeyWindow() else { return }

        let view = LilaSBrandIntroView(skin: skin, isPreview: true, holdExtra: 0.45) {
            guard let hosting = activeHosting else { return }
            activeHosting = nil
            hosting.view.removeFromSuperview()
        }
        let hosting = UIHostingController(rootView: view)
        hosting.view.backgroundColor = .clear
        hosting.view.isOpaque = false
        hosting.view.frame = window.bounds
        hosting.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        activeHosting = hosting
        window.addSubview(hosting.view)
    }

    private static func activeKeyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? scenes.flatMap(\.windows).first
    }
}

// MARK: - Full-Screen Non-Skippable Brand Intro Overlay

/// [小染 20261216] Plays the full 1:1 LilaS Scheme C launch animation natively with Metal + Canvas
/// inside one UIKit container, then fades that single container out with CoreAnimation — no
/// structural swap, no solid-colour curtain, no visible Metal teardown.
struct LilaSBrandIntroView: View {
    let skin: BrandIntroSkin
    var isPreview: Bool = false
    var holdExtra: Double = 0.0
    let onFinished: () -> Void

    var body: some View {
        BrandIntroStageRepresentable(
            skin: skin,
            isPreview: isPreview,
            holdExtra: holdExtra,
            onFinished: onFinished
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .background(Color.clear)
    }
}
