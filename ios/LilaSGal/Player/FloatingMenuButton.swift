// [Codex 2026-12-14] 自由定位。只在松手时存相对位置，旋转后按新的安全区投影。
import SwiftUI

private struct MenuBallState: DynamicProperty {
    @AppStorage("lilas.ball.x") var x = 1.0
    @AppStorage("lilas.ball.y") var y = 0.0
    @AppStorage("lilas.ball.active") var active = 0.9
    @AppStorage("lilas.ball.idle") var idle = 0.35
}

struct FloatingMenuPreferences: View {
    private var ball = MenuBallState()

    var body: some View {
        VStack(spacing: 12) {
            opacityRow("操作时不透明度", value: ball.$active, range: 0.3...1)
            opacityRow("静置 3 秒后不透明度", value: ball.$idle, range: 0.1...ball.active)
            Button("恢复右上角位置") {
                ball.x = 1
                ball.y = 0
            }.font(.subheadline).buttonStyle(.borderless)
        }
        .onChange(of: ball.active) { _, value in if ball.idle > value { ball.idle = value } }
    }

    private func opacityRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(spacing: 3) {
            LabeledContent(title, value: value.wrappedValue.formatted(.percent)).font(.subheadline)
            Slider(value: value, in: range, step: 0.05) { Text(title) }
        }
    }
}

struct FloatingMenuButton: View {
    let onTap: () -> Void
    init(onTap: @escaping () -> Void) { self.onTap = onTap }
    private var ball = MenuBallState()
    @GestureState private var drag: CGSize?
    @State private var idle = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let pad: CGFloat = 32
            let w = max(1, geo.size.width - 2 * pad)
            let h = max(1, geo.size.height - 2 * pad)
            Image(systemName: "ellipsis")
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .lilasGlassCapsule(tint: .black.opacity(0.46))
                .contentShape(Circle())
                .opacity(idle && drag == nil ? ball.idle : ball.active)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.32), value: idle)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        let t = value.translation
                        if hypot(t.width, t.height) < 6 { onTap(); return }
                        ball.x = min(1, max(0, ball.x + t.width / w))
                        ball.y = min(1, max(0, ball.y + t.height / h))
                    })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("游玩控制菜单")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { onTap() }
                .position(x: pad + min(w, max(0, w * ball.x + (drag?.width ?? 0))),
                          y: pad + min(h, max(0, h * ball.y + (drag?.height ?? 0))))
                .task(id: drag == nil) {
                    idle = false
                    guard drag == nil else { return }
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    idle = true
                }
        }
    }
}
