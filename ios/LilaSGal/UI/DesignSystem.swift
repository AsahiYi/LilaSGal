import CoreGraphics
import CoreImage
import CoreText
import SwiftUI
import UIKit

// MARK: - Appearance & Theme Tokens

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "黑色"
        }
    }

    var iconName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.stars.fill"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum LilaSTheme {
    /// Signature Lilac accent (LilaSGal brand hue)
    static let lilac = Color(red: 0.57, green: 0.41, blue: 0.96)
    static let lilacBright = Color(red: 0.71, green: 0.56, blue: 1.00)
    static let roseMist = Color(red: 0.87, green: 0.50, blue: 0.86)

    static func canvasBackground(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.03, green: 0.03, blue: 0.05)
            : Color(red: 0.965, green: 0.962, blue: 0.980)
    }

    static func cardFill(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.065)
            : Color.white.opacity(0.82)
    }

    static func hairline(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.14)
            : Color.black.opacity(0.08)
    }
}

enum LilaSMotion {
    static let snappy = Animation.spring(response: 0.32, dampingFraction: 0.82)
    static let fluid = Animation.spring(response: 0.46, dampingFraction: 0.84)
    static let cinematic = Animation.spring(response: 0.62, dampingFraction: 0.86)
}

enum LilaSHaptics {
    static let preferenceKey = "lilas.haptics.enabled"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: preferenceKey) as? Bool ?? true
    }

    static func light() {
        guard isEnabled else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func medium() {
        guard isEnabled else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    static func soft() {
        guard isEnabled else { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }

    static func selection() {
        guard isEnabled else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

// MARK: - Tactile Spring Button Style

struct ScalePressButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.965

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .brightness(configuration.isPressed ? -0.02 : 0.0)
            .animation(.spring(response: 0.26, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

// MARK: - iOS 26 Native Liquid Glass + Specular Fallback

extension View {
    @ViewBuilder
    func lilasGlassCapsule(tint: Color? = nil, interactive: Bool = true) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if let tint {
                if interactive {
                    self.glassEffect(.regular.tint(tint).interactive(), in: Capsule())
                } else {
                    self.glassEffect(.regular.tint(tint), in: Capsule())
                }
            } else {
                if interactive {
                    self.glassEffect(.regular.interactive(), in: Capsule())
                } else {
                    self.glassEffect(.regular, in: Capsule())
                }
            }
        } else {
            self.lilasFallbackGlassCapsule(tint: tint)
        }
        #else
        self.lilasFallbackGlassCapsule(tint: tint)
        #endif
    }

    private func lilasFallbackGlassCapsule(tint: Color?) -> some View {
        self
            .background {
                ZStack {
                    Capsule().fill(.ultraThinMaterial)
                    if let tint {
                        Capsule().fill(tint.opacity(0.24))
                    }
                }
            }
            .overlay {
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.45), .white.opacity(0.10)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.6
                    )
            }
            .shadow(color: .black.opacity(0.16), radius: 10, x: 0, y: 5)
    }

    @ViewBuilder
    func lilasGlassCircle(tint: Color? = nil, interactive: Bool = true) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if let tint {
                if interactive {
                    self.glassEffect(.regular.tint(tint).interactive(), in: Circle())
                } else {
                    self.glassEffect(.regular.tint(tint), in: Circle())
                }
            } else {
                if interactive {
                    self.glassEffect(.regular.interactive(), in: Circle())
                } else {
                    self.glassEffect(.regular, in: Circle())
                }
            }
        } else {
            self.lilasFallbackGlassCircle(tint: tint)
        }
        #else
        self.lilasFallbackGlassCircle(tint: tint)
        #endif
    }

    private func lilasFallbackGlassCircle(tint: Color?) -> some View {
        self
            .background {
                ZStack {
                    Circle().fill(.ultraThinMaterial)
                    if let tint {
                        Circle().fill(tint.opacity(0.28))
                    }
                }
            }
            .overlay {
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.48), .white.opacity(0.10)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.65
                    )
            }
            .shadow(color: .black.opacity(0.18), radius: 10, x: 0, y: 5)
    }

    @ViewBuilder
    func lilasGlassCard(cornerRadius: CGFloat = 24, tint: Color? = nil, interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if let tint {
                if interactive {
                    self.glassEffect(.regular.tint(tint).interactive(), in: shape)
                } else {
                    self.glassEffect(.regular.tint(tint), in: shape)
                }
            } else {
                if interactive {
                    self.glassEffect(.regular.interactive(), in: shape)
                } else {
                    self.glassEffect(.regular, in: shape)
                }
            }
        } else {
            self.lilasFallbackGlassCard(cornerRadius: cornerRadius, tint: tint)
        }
        #else
        self.lilasFallbackGlassCard(cornerRadius: cornerRadius, tint: tint)
        #endif
    }

    private func lilasFallbackGlassCard(cornerRadius: CGFloat, tint: Color?) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return self
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let tint {
                        shape.fill(tint.opacity(0.14))
                    }
                }
            }
            .overlay {
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.36), .white.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.65
                    )
            }
            .shadow(color: .black.opacity(0.14), radius: 14, x: 0, y: 8)
    }

    @ViewBuilder
    func lilasGlassID<ID: Hashable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ViewBuilder
    func lilasSoftScrollEdges() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: .all)
        } else {
            self
        }
        #else
        self
        #endif
    }

    // [Codex 2026-12-14] 删除仅供旧 Tab 与 Hero 使用的过渡封装。
}

struct LilaSGlassGroup<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder var content: () -> Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

// MARK: - Ambient Cinema Backdrop

struct AmbientBackdropView: View {
    let accentColor: Color
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            LilaSTheme.canvasBackground(for: colorScheme)

            // Primary cinema glow from active cover dominant color
            RadialGradient(
                colors: [
                    accentColor.opacity(colorScheme == .dark ? 0.42 : 0.24),
                    accentColor.opacity(colorScheme == .dark ? 0.14 : 0.08),
                    .clear
                ],
                center: UnitPoint(x: 0.5, y: 0.06),
                startRadius: 20,
                endRadius: 460
            )

            // Secondary subtle Lilac rose-mist counter-light
            RadialGradient(
                colors: [
                    LilaSTheme.roseMist.opacity(colorScheme == .dark ? 0.18 : 0.12),
                    .clear
                ],
                center: UnitPoint(x: 0.92, y: 0.24),
                startRadius: 10,
                endRadius: 320
            )
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.75), value: accentColor)
    }
}

// MARK: - Cover Artwork Loader & CoreImage Dominant Color Extractor

struct LoadedArtwork {
    let image: UIImage?
    let dominantColor: Color
}

@MainActor
final class CoverArtworkCache {
    static let shared = CoverArtworkCache()

    private var memory: [UUID: LoadedArtwork] = [:]
    // [Muse 2026-12-11] 新增：插入顺序数组 + 上限 100 项；原因：memory 字典原来只增不减，游戏一多就常驻一堆封面图；超限淘汰最久未用的（命中时移到队尾，简单 FIFO 近似 LRU，不引入复杂结构）。
    private var order: [UUID] = []
    private static let maxEntries = 100
    private let ciContext = CIContext(options: [.workingColorSpace: NSNull()])

    func cached(for id: UUID) -> LoadedArtwork? {
        // [Muse 2026-12-11] 原文：memory[id]；原因：命中也算“用过”，移到队尾，淘汰时最久未用的先走。
        // memory[id]
        guard let hit = memory[id] else { return nil }
        touch(id)
        return hit
    }

    // [Muse 2026-12-11] 新增：统一入库 + 超限淘汰；原因：load() 里有 4 处 memory[game.id] = result，分散写容易漏淘汰。
    // [Muse 2026-12-11 10:56] 修复：原名 store 与 load(for:store:) 的参数 store: GameLibraryStore 同名，调用 store(...) 会被解析成那个参数（非函数类型），Codemagic 构建 #1 报 cannot call value of non-function type 'GameLibraryStore'；改名为 storeResult。
    private func storeResult(_ result: LoadedArtwork, for id: UUID) {
        if memory[id] == nil {
            order.append(id)
        } else {
            touch(id)
        }
        memory[id] = result
        while order.count > Self.maxEntries, let oldest = order.first {
            order.removeFirst()
            memory.removeValue(forKey: oldest)
        }
    }

    private func touch(_ id: UUID) {
        if let idx = order.firstIndex(of: id) {
            order.remove(at: idx)
            order.append(id)
        }
    }

    func fallbackColor(for game: GameItem) -> Color {
        ProceduralPosterPalette.palette(for: game).accent
    }

    func load(for game: GameItem, store: GameLibraryStore) async -> LoadedArtwork {
        // [Muse 2026-12-11] 原文：if let hit = memory[game.id] { return hit }；原因：命中也要刷新使用顺序，改走 cached(for:)。
        // if let hit = memory[game.id] {
        //     return hit
        // }
        if let hit = cached(for: game.id) {
            return hit
        }

        let fallback = fallbackColor(for: game)

        // Priority 1: Sandboxed online-matched or user-picked custom cover
        if let customURL = store.resolvedCustomCoverURL(for: game) {
            let customData: Data? = await Task.detached(priority: .utility) {
                try? Data(contentsOf: customURL)
            }.value
            if let data = customData, let uiImage = UIImage(data: data) {
                let extracted = extractVibrantColor(from: uiImage) ?? fallback
                let result = LoadedArtwork(image: uiImage, dominantColor: extracted)
                // [Muse 2026-12-11] 原文：memory[game.id] = result；原因：改走统一入库，超限淘汰。
                // memory[game.id] = result
                storeResult(result, for: game.id)
                return result
            }
        }

        // Priority 2: Local cover detected inside the game folder
        guard !game.coverRelPath.isEmpty,
              let resolved = store.resolveGameURL(for: game) else {
            let result = LoadedArtwork(image: nil, dominantColor: fallback)
            // [Muse 2026-12-11] 原文：memory[game.id] = result；原因：改走统一入库，超限淘汰。
            // memory[game.id] = result
            storeResult(result, for: game.id)
            return result
        }

        let fileURL = resolved.url.appendingPathComponent(game.coverRelPath)
        let imageData: Data? = await Task.detached(priority: .utility) {
            try? Data(contentsOf: fileURL)
        }.value
        resolved.stopScope()

        guard let data = imageData, let uiImage = UIImage(data: data) else {
            let result = LoadedArtwork(image: nil, dominantColor: fallback)
            // [Muse 2026-12-11] 原文：memory[game.id] = result；原因：改走统一入库，超限淘汰。
            // memory[game.id] = result
            storeResult(result, for: game.id)
            return result
        }

        let extracted = extractVibrantColor(from: uiImage) ?? fallback
        let result = LoadedArtwork(image: uiImage, dominantColor: extracted)
        // [Muse 2026-12-11] 原文：memory[game.id] = result；原因：改走统一入库，超限淘汰。
        // memory[game.id] = result
        storeResult(result, for: game.id)
        return result
    }

    func invalidate(for id: UUID) {
        memory.removeValue(forKey: id)
        // [Muse 2026-12-11] 新增：同步清掉顺序数组；原因：否则 order 里留着已失效的 id，淘汰时会空转、且计数失真。
        order.removeAll { $0 == id }
    }

    private func extractVibrantColor(from image: UIImage) -> Color? {
        guard let ciImage = CIImage(image: image) else { return nil }
        let extent = ciImage.extent
        guard extent.width > 0, extent.height > 0 else { return nil }

        let filter = CIFilter(
            name: "CIAreaAverage",
            parameters: [
                kCIInputImageKey: ciImage,
                kCIInputExtentKey: CIVector(cgRect: extent)
            ]
        )
        guard let outputImage = filter?.outputImage else { return nil }

        var bitmap = [UInt8](repeating: 0, count: 4)
        ciContext.render(
            outputImage,
            toBitmap: &bitmap,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: nil
        )

        let r = CGFloat(bitmap[0]) / 255.0
        let g = CGFloat(bitmap[1]) / 255.0
        let b = CGFloat(bitmap[2]) / 255.0

        var h: CGFloat = 0
        var s: CGFloat = 0
        var v: CGFloat = 0
        var a: CGFloat = 0
        UIColor(red: r, green: g, blue: b, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &a)

        // Gently boost dim/desaturated covers so the ambient cinema glow stays lush and legible
        let boostedS = max(s, 0.38)
        let boostedV = min(max(v, 0.52), 0.88)
        return Color(hue: Double(h), saturation: Double(boostedS), brightness: Double(boostedV))
    }
}

// MARK: - Editorial Japanese Artbook Procedural Cover (When No Cover File Exists)

struct ProceduralPosterPalette {
    let top: Color
    let bottom: Color
    let accent: Color

    static let presets: [ProceduralPosterPalette] = [
        // Twilight Lilac
        ProceduralPosterPalette(
            top: Color(red: 0.25, green: 0.16, blue: 0.48),
            bottom: Color(red: 0.08, green: 0.07, blue: 0.18),
            accent: Color(red: 0.64, green: 0.48, blue: 0.98)
        ),
        // Sakura Dusk
        ProceduralPosterPalette(
            top: Color(red: 0.48, green: 0.20, blue: 0.36),
            bottom: Color(red: 0.13, green: 0.07, blue: 0.16),
            accent: Color(red: 0.92, green: 0.52, blue: 0.72)
        ),
        // Midnight Ocean
        ProceduralPosterPalette(
            top: Color(red: 0.11, green: 0.25, blue: 0.45),
            bottom: Color(red: 0.05, green: 0.09, blue: 0.18),
            accent: Color(red: 0.35, green: 0.68, blue: 0.96)
        ),
        // Celadon Moon
        ProceduralPosterPalette(
            top: Color(red: 0.12, green: 0.34, blue: 0.34),
            bottom: Color(red: 0.05, green: 0.11, blue: 0.14),
            accent: Color(red: 0.36, green: 0.82, blue: 0.76)
        ),
        // Sunset Amber
        ProceduralPosterPalette(
            top: Color(red: 0.46, green: 0.24, blue: 0.18),
            bottom: Color(red: 0.14, green: 0.08, blue: 0.10),
            accent: Color(red: 0.96, green: 0.62, blue: 0.38)
        ),
        // Iris Velvet
        ProceduralPosterPalette(
            top: Color(red: 0.20, green: 0.20, blue: 0.46),
            bottom: Color(red: 0.07, green: 0.07, blue: 0.16),
            accent: Color(red: 0.56, green: 0.58, blue: 0.98)
        ),
    ]

    static func palette(for game: GameItem) -> ProceduralPosterPalette {
        var hash: UInt64 = 1469598103934665603
        for byte in (game.title + "|" + game.engineId).utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return presets[Int(hash % UInt64(presets.count))]
    }
}

struct GamePosterArtworkView: View {
    let game: GameItem
    let image: UIImage?
    var compact: Bool = false

    private var palette: ProceduralPosterPalette {
        ProceduralPosterPalette.palette(for: game)
    }

    private var watermarkGlyph: String {
        let trimmed = game.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "L" }
        return String(first).uppercased()
    }

    var body: some View {
        // Color.clear isolates layout bounds so portrait/tall covers using scaledToFill()
        // NEVER stretch a parent ZStack or push overlaid CTA buttons past the clip edge.
        Color.clear
            .overlay {
                ZStack {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        // Curated Japanese editorial artbook poster
                        LinearGradient(
                            colors: [palette.top, palette.bottom],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )

                        // Soft atmospheric light orb
                        RadialGradient(
                            colors: [palette.accent.opacity(0.42), .clear],
                            center: UnitPoint(x: 0.78, y: 0.22),
                            startRadius: 6,
                            endRadius: compact ? 80 : 180
                        )

                        // Subtle diagonal film sheen
                        LinearGradient(
                            colors: [.clear, .white.opacity(0.08), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )

                        // Oversized serif watermark glyph
                        Text(watermarkGlyph)
                            .font(.system(size: compact ? 52 : 112, weight: .ultraLight, design: .serif))
                            .foregroundStyle(.white.opacity(0.11))
                            .offset(x: compact ? 10 : 28, y: compact ? 6 : 10)

                        // Delicate book-spine highlight on the left edge
                        HStack(spacing: 0) {
                            LinearGradient(
                                colors: [.white.opacity(0.24), .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: compact ? 4 : 8)
                            Spacer()
                        }

                        if !compact {
                            VStack(alignment: .leading, spacing: 6) {
                                Spacer()
                                Text(game.engineId.uppercased())
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .tracking(1.6)
                                    .foregroundStyle(palette.accent.opacity(0.95))

                                Text(game.title)
                                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.95))
                                    .lineLimit(3)
                                    .shadow(color: .black.opacity(0.4), radius: 4, x: 0, y: 2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                        }
                    }
                }
            }
            .clipped()
    }
}

// MARK: - Dynamic Custom Font Helper (For Live Galgame Dialogue Font Preview)

struct InstalledFontInfo: Identifiable, Hashable {
    let url: URL
    let fileName: String
    let postScriptName: String?

    var id: String { fileName }

    var displayName: String {
        url.deletingPathExtension().lastPathComponent
    }
}

enum FontRegistryHelper {
    private static var registeredURLs: Set<URL> = []

    static func inspectAndRegister(url: URL) -> InstalledFontInfo {
        if !registeredURLs.contains(url) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            registeredURLs.insert(url)
        }
        var psName: String?
        if let provider = CGDataProvider(url: url as CFURL),
           let cgFont = CGFont(provider),
           let name = cgFont.postScriptName as String? {
            psName = name
        }
        return InstalledFontInfo(url: url, fileName: url.lastPathComponent, postScriptName: psName)
    }
}
