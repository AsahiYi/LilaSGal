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
                    Circle().fill(spectrum).opacity(0.065).blendMode(.screen)
                    Circle().fill(AngularGradient(colors: [.clear, .white.opacity(0.31), .clear, .clear,
                                                           .clear, .white.opacity(0.15), .clear, .clear, .clear],
                                                  center: .center, angle: .degrees(-76)))
                    inscription
                }
                .frame(width: d * 0.968, height: d * 0.968)
                .mask(Annulus(inner: 0.188))
                .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 0.7))

                ForEach([0.986, 0.975, 0.951, 0.929, 0.186, 0.169, 0.137, 0.106], id: \.self) { s in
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

private struct Annulus: Shape {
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
            if let image {
                // [Codex 2026-12-14] 原正中裁切会让盘心挡脸。方形图用偏左印刷，右侧留作烫银色带。
                let aspect = image.size.width / max(1, image.size.height)
                if onDisc && (0.92...1.08).contains(aspect) {
                    LinearGradient(colors: [tint, .indigo, tint], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(uiImage: image).resizable().interpolation(.high).scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .offset(x: -size.width * 0.21)
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0.58),
                                                     .init(color: .clear, location: 0.79)],
                                             startPoint: .leading, endPoint: .trailing))
                    Text("AriaS").font(.system(size: size.width * 0.08, weight: .semibold, design: .serif))
                        .italic().foregroundStyle(.white.opacity(0.88))
                        .rotationEffect(.degrees(90)).position(x: size.width * 0.82, y: size.height * 0.5)
                } else {
                    let ratio = max(size.width / max(1, image.size.width), size.height / max(1, image.size.height))
                    Image(uiImage: image).resizable().interpolation(.high)
                        .frame(width: image.size.width * ratio, height: image.size.height * ratio)
                        .position(x: size.width / 2, y: size.height / 2 + max(0, image.size.height * ratio - size.height) * 0.28)
                }
            } else {
                moonlight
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
