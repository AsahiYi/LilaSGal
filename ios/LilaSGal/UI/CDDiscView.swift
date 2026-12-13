// [Muse 2026-12-11] 新增文件（作者 Muse，UI 原为 Neon 负责）：CD 盘面 / jewel case / 唱机组件。
// 原因：Yi 拍板 A+B 混合首页原型（docs/UI-DESIGN-CD.md §2 推荐方案、§3 CD 合成规格）；
// 封面圆形裁切作盘面印刷 + 银圈 + 彩虹衍射光泽 + 中心透明环轴孔。Neon 的程序化封面
// （GamePosterArtworkView / ProceduralPosterPalette）与丁香紫设计系统全部复用，不替换。
import SwiftUI
import UIKit

// MARK: - Disc artwork cache (tiered downsampling)

// [Muse 2026-12-11] 新增：盘面图分档缓存；原因：docs/UI-DESIGN-CD.md §3.4——列表滚动只贴图、
// 不每帧重绘；封面原图按使用尺寸档（架子小图/唱机中图/详情大图）降采样后缓存，
// 键 = 游戏 ID + 尺寸档，封面变更时由 coverRevision 变化触发视图重载、旧图自然淘汰（上限 120 项）。
@MainActor
final class CDDiscArtworkCache {
    static let shared = CDDiscArtworkCache()
    private var memory: [String: UIImage] = [:]
    private var order: [String] = []
    private static let maxEntries = 120

    func discImage(for game: GameItem, source: UIImage?, targetPoints: CGFloat) -> UIImage? {
        guard let source else { return nil }
        let tier = targetPoints <= 180 ? "s" : (targetPoints <= 340 ? "m" : "l")
        let key = "\(game.id.uuidString)|\(tier)|\(source.size.width)x\(source.size.height)"
        if let hit = memory[key] { return hit }
        let pixels = max(targetPoints, 64) * 2 // @2x 足够，省内存
        let scale = min(1, pixels / max(source.size.width, source.size.height))
        let rendered: UIImage
        if scale < 1 {
            let size = CGSize(width: source.size.width * scale, height: source.size.height * scale)
            rendered = UIGraphicsImageRenderer(size: size).image { _ in
                source.draw(in: CGRect(origin: .zero, size: size))
            }
        } else {
            rendered = source
        }
        memory[key] = rendered
        order.append(key)
        while order.count > Self.maxEntries, let oldest = order.first {
            order.removeFirst()
            memory.removeValue(forKey: oldest)
        }
        return rendered
    }
}

// MARK: - CD Disc

/// [Muse 2026-12-11] 新增：单张 CD 盘面。构成由外到内（docs/UI-DESIGN-CD.md §3.2）：
/// 边缘银圈 → 封面圆形印刷区 → 同心圆纹理 → 彩虹衍射光泽层 → 中心透明环 + 轴孔。
struct CDDiscView: View {
    let game: GameItem
    let image: UIImage?
    var diameter: CGFloat = 260
    /// 盘面旋转角（唱机旋转时由外部驱动；光泽层不随盘转，模拟固定光源）
    var rotationDegrees: Double = 0
    /// 光泽角度（拖动/倾斜时变化）
    var sheenDegrees: Double = -35
    var showsShadow: Bool = true

    @Environment(\.colorScheme) private var colorScheme

    private var palette: ProceduralPosterPalette {
        ProceduralPosterPalette.palette(for: game)
    }

    var body: some View {
        ZStack {
            // 盘体底（银色基底，印刷区未覆盖处透出）
            Circle()
                .fill(
                    AngularGradient(
                        colors: [
                            Color(white: 0.92), Color(white: 0.72), Color(white: 0.95),
                            Color(white: 0.68), Color(white: 0.90), Color(white: 0.75),
                            Color(white: 0.92)
                        ],
                        center: .center
                    )
                )

            // 盘面印刷区：封面圆形裁切（焦点上移保脸），无封面用 Neon 程序化封面兜底
            Group {
                if let disc = CDDiscArtworkCache.shared.discImage(for: game, source: image, targetPoints: diameter) {
                    Image(uiImage: disc)
                        .resizable()
                        .scaledToFill()
                        .offset(y: -diameter * 0.06)
                } else {
                    GamePosterArtworkView(game: game, image: nil, compact: diameter < 200)
                }
            }
            .frame(width: diameter * 0.965, height: diameter * 0.965)
            .clipShape(Circle())
            .rotationEffect(.degrees(rotationDegrees))

            // 同心圆数据轨纹理（极淡，不抢封面）
            ForEach([0.88, 0.76, 0.64], id: \.self) { ratio in
                Circle()
                    .strokeBorder(.white.opacity(0.10), lineWidth: 0.6)
                    .frame(width: diameter * ratio, height: diameter * ratio)
            }

            // 彩虹衍射光泽层：扇形彩虹渐变 screen 混合，角度由 sheenDegrees 控制
            Circle()
                .fill(
                    AngularGradient(
                        stops: [
                            .init(color: .clear, location: 0.00),
                            .init(color: Color(red: 1.0, green: 0.45, blue: 0.75).opacity(0.20), location: 0.10),
                            .init(color: Color(red: 0.45, green: 0.85, blue: 1.0).opacity(0.22), location: 0.20),
                            .init(color: Color(red: 0.55, green: 1.0, blue: 0.70).opacity(0.16), location: 0.30),
                            .init(color: .clear, location: 0.42),
                            .init(color: .clear, location: 0.55),
                            .init(color: Color(red: 0.65, green: 0.55, blue: 1.0).opacity(0.18), location: 0.66),
                            .init(color: Color(red: 1.0, green: 0.80, blue: 0.45).opacity(0.14), location: 0.76),
                            .init(color: .clear, location: 0.88)
                        ],
                        center: .center
                    )
                )
                .frame(width: diameter * 0.965, height: diameter * 0.965)
                .rotationEffect(.degrees(sheenDegrees))
                .blendMode(.screen)
                .allowsHitTesting(false)

            // 固定柔光（静止时也有一道，docs §3.2）
            Circle()
                .fill(
                    LinearGradient(
                        colors: [.white.opacity(0.20), .clear, .clear, .black.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: diameter * 0.965, height: diameter * 0.965)
                .allowsHitTesting(false)

            // 中心透明环（透出环境光感）+ 厂牌小字
            Circle()
                .fill(.ultraThinMaterial)
                .frame(width: diameter * 0.30, height: diameter * 0.30)
                .overlay {
                    Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.7)
                }
            Text("AriaS · \(game.engineId.uppercased())") // [Muse 2026-12-13] 原 LilaSGal，改名 AriaS
                .font(.system(size: max(7, diameter * 0.032), weight: .semibold, design: .monospaced))
                .tracking(1.2)
                .foregroundStyle(.primary.opacity(0.55))
                .offset(y: diameter * 0.115)

            // 轴孔
            Circle()
                .fill(colorScheme == .dark ? Color(white: 0.08) : Color(white: 0.22))
                .frame(width: diameter * 0.13, height: diameter * 0.13)
                .overlay {
                    Circle().strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.65), .white.opacity(0.08)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1.2
                    )
                }
                .overlay {
                    Circle()
                        .fill(palette.accent.opacity(0.85))
                        .frame(width: diameter * 0.035, height: diameter * 0.035)
                }
        }
        .frame(width: diameter, height: diameter)
        .shadow(color: .black.opacity(showsShadow ? (colorScheme == .dark ? 0.55 : 0.28) : 0),
                radius: diameter * 0.06, x: 0, y: diameter * 0.035)
        .accessibilityLabel("\(game.title) 的光盘")
    }
}

// MARK: - Jewel Case (CD 架格位)

/// [Muse 2026-12-11] 新增：jewel case 盒装形态——透明盒面反光 + 左侧书脊 + 盘在盒内；
/// 选中时盘向上滑出盒外（docs/UI-DESIGN-CD.md §3.3）。点盒只选中/滑出，不直接启动（防误触）。
struct CDJewelCaseView: View {
    let game: GameItem
    let image: UIImage?
    var isSelected: Bool = false
    var accent: Color = LilaSTheme.lilac

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let discD = w * 0.86
            ZStack(alignment: .bottom) {
                // 盘（选中时滑出盒外）
                CDDiscView(game: game, image: image, diameter: discD,
                           sheenDegrees: isSelected ? 25 : -35)
                    .offset(x: w * 0.05, y: isSelected ? -w * 0.34 : -w * 0.04)
                    .animation(reduceMotion ? nil : LilaSMotion.cinematic, value: isSelected)

                // 盒体
                let caseShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                ZStack(alignment: .leading) {
                    caseShape
                        .fill(colorScheme == .dark ? Color.white.opacity(0.07) : Color.white.opacity(0.16))
                    // 书脊
                    HStack(spacing: 0) {
                        Rectangle()
                            .fill(LinearGradient(colors: [accent.opacity(0.85), accent.opacity(0.45)],
                                                 startPoint: .top, endPoint: .bottom))
                            .frame(width: max(13, w * 0.085))
                            .overlay {
                                Text(game.title)
                                    .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .rotationEffect(.degrees(-90))
                                    .frame(width: w * 0.92)
                            }
                        Spacer()
                    }
                    // 盒面塑料反光斜纹（静态高光，不是 UI 玻璃，docs §4.2）
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(0.34), location: 0.0),
                            .init(color: .white.opacity(0.05), location: 0.32),
                            .init(color: .clear, location: 0.55),
                            .init(color: .white.opacity(0.14), location: 0.82),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .clipShape(caseShape)
                    // 铰链线
                    VStack {
                        Spacer()
                        Rectangle().fill(.white.opacity(0.22)).frame(height: 0.7)
                            .padding(.bottom, 5)
                    }
                }
                .frame(width: w, height: w * 0.98)
                .overlay {
                    caseShape.strokeBorder(
                        isSelected ? accent.opacity(0.85) : .white.opacity(colorScheme == .dark ? 0.22 : 0.55),
                        lineWidth: isSelected ? 1.6 : 0.7
                    )
                }
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.45 : 0.18),
                        radius: 9, x: 0, y: 6)
            }
            .frame(width: w, height: w * 1.30, alignment: .bottom)
        }
        .aspectRatio(1 / 1.30, contentMode: .fit)
    }
}

// MARK: - Turntable (顶部唱机)

/// [Muse 2026-12-11] 新增：顶部唱机区——转盘 + 旋转盘面 + 唱臂 + 玻璃播放钮。
/// 旋转只转盘面图层、光泽固定（docs §3.4）；Reduce Motion 时停转。
struct CDTurntableView: View {
    let game: GameItem
    let image: UIImage?
    let accent: Color
    let isPlaying: Bool
    let onPlay: () -> Void
    let onDetail: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spin = false

    private var recencyText: String {
        if let played = game.lastPlayedAt {
            let rel = RelativeDateTimeFormatter()
            rel.unitsStyle = .short
            rel.locale = Locale(identifier: "zh_CN")
            return "最近游玩 · \(rel.localizedString(for: played, relativeTo: Date()))"
        }
        return "新收录 · \(game.importMode.badgeText)"
    }

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                // 唱机面板（Liquid Glass，docs §4.1 悬浮/操作层）
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .fill(.clear)
                    .lilasGlassCard(cornerRadius: 30, tint: accent.opacity(0.28), interactive: false)

                // 转盘
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(white: colorScheme == .dark ? 0.20 : 0.88),
                                     Color(white: colorScheme == .dark ? 0.10 : 0.72)],
                            center: .center, startRadius: 10, endRadius: 150
                        )
                    )
                    .frame(width: 240, height: 240)
                    .overlay {
                        Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.8)
                    }
                    .shadow(color: .black.opacity(0.30), radius: 16, x: 0, y: 10)

                CDDiscView(game: game, image: image, diameter: 224,
                           rotationDegrees: spin && !reduceMotion ? 360 : 0,
                           sheenDegrees: -35)
                    .animation(
                        reduceMotion ? nil : .linear(duration: 14).repeatForever(autoreverses: false),
                        value: spin
                    )

                // 唱臂
                tonearm
                    .offset(x: 118, y: -96)
            }
            .frame(height: 278)
            .padding(.horizontal, 18)
            .onAppear { spin = true }
            .onChange(of: game.id) { _, _ in
                spin = false
                DispatchQueue.main.async { spin = true }
            }

            VStack(spacing: 5) {
                Text(game.title)
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 24)
                HStack(spacing: 8) {
                    Text(game.engineName)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(accent.opacity(0.85), in: Capsule())
                    Text(recencyText)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }

            LilaSGlassGroup(spacing: 10) {
                HStack(spacing: 10) {
                    Button(action: onPlay) {
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 14, weight: .bold))
                            Text(game.lastPlayedAt == nil ? "放上唱臂 · 开始" : "放上唱臂 · 继续")
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                        .lilasGlassCapsule(tint: accent, interactive: true)
                    }
                    .buttonStyle(ScalePressButtonStyle())
                    .accessibilityLabel("启动 \(game.title)")

                    Button(action: onDetail) {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .lilasGlassCapsule(tint: nil, interactive: true)
                    }
                    .buttonStyle(ScalePressButtonStyle())
                    .accessibilityLabel("\(game.title) 详情")
                }
            }
        }
        .padding(.top, 96) // 让开导航栏+搜索框（原型值，真机再调）
    }

    private var tonearm: some View {
        ZStack {
            // 臂座
            Circle()
                .fill(LinearGradient(colors: [Color(white: 0.85), Color(white: 0.55)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 44, height: 44)
                .overlay { Circle().strokeBorder(.white.opacity(0.5), lineWidth: 0.8) }
                .shadow(color: .black.opacity(0.35), radius: 6, x: 0, y: 4)
            Circle().fill(accent).frame(width: 12, height: 12)
            // 臂杆（指向盘面）
            Capsule()
                .fill(LinearGradient(colors: [Color(white: 0.92), Color(white: 0.62)],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(width: 128, height: 7)
                .rotationEffect(.degrees(128))
                .offset(x: -38, y: 44)
                .shadow(color: .black.opacity(0.30), radius: 4, x: 0, y: 3)
            // 唱头
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(accent)
                .frame(width: 20, height: 13)
                .rotationEffect(.degrees(38))
                .offset(x: -82, y: 84)
                .shadow(color: .black.opacity(0.35), radius: 4, x: 0, y: 3)
        }
        .allowsHitTesting(false)
    }
}
