// [Codex 2026-12-13] 直接合成实体 CD 的印刷层、半透明盘心和衍射层。无封面时绘制海上月夜。
import SwiftUI

struct AlbumDisc: View {
    let image: UIImage?
    let tint: Color
    // [Codex 2026-12-14] 原 angle 改由外层整体变换，避免每帧重绘刻字和印刷层。盘心外径从 29% 收至约 18%。
    let number: Int
    let seed: Int

    private let foil: [Color] = [
        .white, .cyan, .white, .indigo, .pink, .orange, .white, .mint,
        .blue, .purple, .white, .gray, .white, .cyan, .indigo, .pink, .white
    ]

    var body: some View {
        GeometryReader { proxy in
            let d = min(proxy.size.width, proxy.size.height)
            let spectrum = AngularGradient(colors: foil, center: .center, angle: .degrees(17))
            ZStack {
                // Inner aperture is genuinely open, so the same background shows through in both modes.
                Circle().fill(spectrum)
                    .overlay(Circle().fill(.white.opacity(0.16)))
                    .overlay(Circle().strokeBorder(.white.opacity(0.95), lineWidth: d * 0.004))
                    .overlay(Circle().strokeBorder(.black.opacity(0.28), lineWidth: 0.5))
                    .mask(Annulus(inner: 0.168))

                ZStack {
                    AlbumPrint(image: image, tint: tint, seed: seed, onDisc: true)
                    LinearGradient(stops: [.init(color: .clear, location: 0.64),
                                           .init(color: .black.opacity(0.64), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                    Circle().fill(spectrum).opacity(0.13).blendMode(.screen)
                    Circle().fill(AngularGradient(colors: [.clear, .white.opacity(0.38), .clear, .clear,
                                                           .clear, .white.opacity(0.21), .clear, .clear, .clear],
                                                  center: .center, angle: .degrees(-76)))
                    inscription
                }
                .frame(width: d * 0.945, height: d * 0.945)
                .mask(Annulus(inner: 0.198))
                .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 0.7))

                // [Codex 2026-12-14] 原 96.8% 满印。留出镀银读写环和压制内圈，静态光栅随整盘合成。
                Circle().strokeBorder(.black.opacity(0.26), lineWidth: d * 0.006)
                    .frame(width: d * 0.952, height: d * 0.952)
                Circle().strokeBorder(spectrum, lineWidth: d * 0.012)
                    .frame(width: d * 0.196, height: d * 0.196)
                ForEach([0.988, 0.973, 0.966, 0.957, 0.939, 0.911, 0.189, 0.179, 0.166, 0.141, 0.123, 0.106], id: \.self) { s in
                    Circle().strokeBorder(.white.opacity(0.64), lineWidth: 0.65)
                        .frame(width: d * s, height: d * s)
                }
                Circle().fill(.white.opacity(0.18))
                    .overlay(Circle().fill(spectrum).opacity(0.28))
                    .frame(width: d * 0.168, height: d * 0.168)
                    .mask(Annulus(inner: 0.61))
                Circle().strokeBorder(.black.opacity(0.35), lineWidth: d * 0.005)
                    .frame(width: d * 0.106, height: d * 0.106)
            }
            .frame(width: d, height: d)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private var inscription: some View {
        Canvas { ctx, size in
            let d = size.width
            let letters = Array("AriaS   ✦   VISUAL NOVEL   /   DISC " + String(format: "%02d", number) + "   ✦   by LilaS")
            ctx.translateBy(x: d / 2, y: d / 2)
            for (i, letter) in letters.enumerated() {
                var glyph = ctx
                glyph.rotate(by: .radians((Double(letters.count - 1) / 2 - Double(i)) * 0.049))
                let text = Text(String(letter)).font(.system(size: d * 0.023, weight: .medium, design: .monospaced))
                    .foregroundColor(.white)
                glyph.draw(text, at: CGPoint(x: 0, y: d * 0.451))
            }
        }
    }
}

struct Annulus: Shape {
    let inner: CGFloat
    func path(in rect: CGRect) -> Path {
        var p = Path(ellipseIn: rect)
        let hole = rect.insetBy(dx: rect.width * (1 - inner) / 2, dy: rect.height * (1 - inner) / 2)
        p.addPath(Path(UIBezierPath(ovalIn: hole).reversing().cgPath))
        return p
    }
}

struct AlbumPrint: View {
    let image: UIImage?
    let tint: Color
    let seed: Int
    var onDisc = false

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            // [Codex 2026-12-14] 原 onDisc && (0.92...1.08).contains(aspect) 仅处理方图。
            // 盘面统一偏印，缩略图保留封面原构图；缺图也走相同的烫银工序。
            if let image {
                let ratio = max(size.width / max(1, image.size.width), size.height / max(1, image.size.height))
                if onDisc { tint }
                Image(uiImage: image).resizable().interpolation(.high)
                    .frame(width: image.size.width * ratio, height: image.size.height * ratio)
                    .position(x: size.width * (onDisc ? 0.32 : 0.5),
                              y: size.height / 2 + max(0, image.size.height * ratio - size.height) * 0.28)
            } else {
                moonlight
            }
            if onDisc {
                LinearGradient(stops: [.init(color: .clear, location: 0.53),
                                       .init(color: tint, location: 0.81),
                                       .init(color: .indigo, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .center, endPoint: .trailing)
                HStack(spacing: size.width * 0.025) {
                    Capsule().frame(width: size.width * 0.065, height: 1)
                    Text("AriaS").font(.system(size: size.width * 0.086, weight: .semibold, design: .serif)).italic()
                    Capsule().frame(width: size.width * 0.065, height: 1)
                }
                .foregroundStyle(LinearGradient(colors: [.white, .cyan.opacity(0.8), .white], startPoint: .leading, endPoint: .trailing))
                .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                .rotationEffect(.degrees(90)).position(x: size.width * 0.818, y: size.height * 0.5)
            }
        }.clipped()
    }

    private var moonlight: some View {
        Canvas { context, size in
            let d = size.width
            context.scaleBy(x: d, y: size.height)
            let navy = Color(red: 0.06, green: 0.07, blue: 0.24)
            let apricot = Color(red: 1, green: 0.76, blue: 0.66)
            let horizon = CGPoint(x: 0.5, y: 0.64)
            let box = Path(CGRect(x: 0, y: 0, width: 1, height: 1))
            context.fill(box, with: .linearGradient(Gradient(colors: [navy, tint, apricot]), startPoint: .zero, endPoint: CGPoint(x: 0, y: 0.98)))
            func noise(_ i: Int) -> CGFloat {
                let x = sin(Double(i + seed * 199) * 73.813) * 9214.234
                return CGFloat(x - floor(x))
            }
            let sun = CGPoint(x: 0.32 + 0.34 * noise(7), y: 0.265)
            context.fill(box, with: .radialGradient(Gradient(colors: [.white.opacity(0.67), .clear]), center: sun, startRadius: 0, endRadius: 0.27))
            context.fill(Path(ellipseIn: CGRect(x: sun.x - 0.089, y: sun.y - 0.089, width: 0.178, height: 0.178)), with: .color(.white))
            let small = d < 100
            for i in 0..<(small ? 24 : 190) {
                let radius = 0.001 + 0.004 * noise(i + 300)
                let star = CGRect(x: noise(i), y: noise(i + 200) * 0.58, width: radius, height: radius)
                context.fill(Path(ellipseIn: star), with: .color(.white.opacity(0.78)))
            }
            for n in 0..<3 {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: 0.68))
                for i in 0...64 {
                    let x = CGFloat(i) / 64
                    let y = 0.59 + CGFloat(n) * 0.038 - abs(x - 0.5) * 0.22 + sin(x * 18 + CGFloat(n)) * 0.036 + noise(i + n) * 0.022
                    path.addLine(to: CGPoint(x: x, y: y))
                }
                path.addLine(to: CGPoint(x: 1, y: 0.68))
                context.fill(path, with: .color(navy.opacity(0.27 + Double(n) * 0.21)))
            }
            let sea = Path(CGRect(x: 0, y: horizon.y, width: 1, height: 0.36))
            context.fill(sea, with: .linearGradient(Gradient(colors: [tint, navy]), startPoint: horizon, endPoint: CGPoint(x: 0.5, y: 1)))
            for i in 0..<(small ? 32 : 310) {
                let y = noise(i + 500) * 0.36
                let x = i % 2 == 0 ? sun.x + (noise(i) - 0.5) * (0.08 + y) : noise(i)
                let glint = CGRect(x: x, y: horizon.y + y, width: 0.003 + noise(i + 45) * 0.053, height: 0.0018 + y * 0.007)
                context.fill(Path(glint), with: .color(.white.opacity(i % 2 == 0 ? 0.68 : 0.24)))
            }
        }
    }
}
