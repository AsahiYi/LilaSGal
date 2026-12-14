import SwiftUI

private struct MenuBallState: DynamicProperty {
    @AppStorage("lilas.ball.x") var x = 1.0
    @AppStorage("lilas.ball.y") var y = 0.0
    @AppStorage("lilas.ball.active") var active = 0.9
    @AppStorage("lilas.ball.idle") var idle = 0.35
}

struct FloatingQuickAction: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    var isDestructive: Bool = false
    let perform: () -> Void
}

struct FloatingMenuPreferences: View {
    private var ball = MenuBallState()

    var body: some View {
        VStack(spacing: 12) {
            opacityRow("操作时不透明度", value: ball.$active, range: 0.3...1)
            opacityRow("静置 3 秒后不透明度", value: ball.$idle, range: 0.1...ball.active)
            Button("恢复右上角位置") {
                LilaSHaptics.selection()
                ball.x = 1
                ball.y = 0
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
        }
        .onChange(of: ball.active) { _, value in
            if ball.idle > value { ball.idle = value }
        }
    }

    private func opacityRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(spacing: 3) {
            LabeledContent(title, value: value.wrappedValue.formatted(.percent)).font(.subheadline)
            Slider(value: value, in: range, step: 0.05) { Text(title) }
        }
    }
}

/// Draggable Liquid Glass floating control ball:
/// - Single tap: expands compact Liquid Glass quick-action pill bar beside the ball (no full-screen occlusion)
/// - Long press (~0.38s): opens the full in-game control menu sheet
/// - Drag: freely repositions with normalized coordinates across orientations
struct FloatingMenuButton: View {
    let quickActions: [FloatingQuickAction]
    let onOpenFullMenu: () -> Void
    @Binding var isQuickMenuOpen: Bool

    init(
        quickActions: [FloatingQuickAction],
        onOpenFullMenu: @escaping () -> Void,
        isQuickMenuOpen: Binding<Bool>
    ) {
        self.quickActions = quickActions
        self.onOpenFullMenu = onOpenFullMenu
        self._isQuickMenuOpen = isQuickMenuOpen
    }

    private var ball = MenuBallState()
    @GestureState private var drag: CGSize?
    @State private var idle = false
    @State private var longPressTask: Task<Void, Never>?
    @State private var longPressFired = false
    @State private var isPressing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let pad: CGFloat = 32
            let w = max(1, geo.size.width - 2 * pad)
            let h = max(1, geo.size.height - 2 * pad)
            let ballX = pad + min(w, max(0, w * ball.x + (drag?.width ?? 0)))
            let ballY = pad + min(h, max(0, h * ball.y + (drag?.height ?? 0)))
            let openToLeft = ballX > geo.size.width * 0.5

            ZStack {
                // Transparent outside-tap dismiss layer only while quick menu is expanded
                if isQuickMenuOpen {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            closeQuickMenu()
                        }
                }

                // Compact Liquid Glass quick-action bar positioned cleanly beside the ball
                if isQuickMenuOpen {
                    quickActionBar
                        .position(
                            x: quickBarCenterX(ballX: ballX, openToLeft: openToLeft, containerWidth: geo.size.width),
                            y: min(max(ballY, 44), max(44, geo.size.height - 44))
                        )
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .asymmetric(
                                    insertion: .scale(scale: 0.86, anchor: openToLeft ? .trailing : .leading).combined(with: .opacity),
                                    removal: .scale(scale: 0.90, anchor: openToLeft ? .trailing : .leading).combined(with: .opacity)
                                )
                        )
                }

                // Floating Liquid Glass ball
                Image(systemName: isQuickMenuOpen ? "xmark" : "ellipsis")
                    .font(.system(size: isQuickMenuOpen ? 16 : 19, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .lilasGlassCapsule(tint: isQuickMenuOpen ? LilaSTheme.lilac.opacity(0.42) : .black.opacity(0.46))
                    .scaleEffect(isPressing ? 0.92 : 1.0)
                    .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72), value: isPressing)
                    .contentShape(Circle())
                    .opacity((idle && drag == nil && !isQuickMenuOpen) ? ball.idle : ball.active)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.30), value: idle)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .updating($drag) { value, state, _ in
                                if hypot(value.translation.width, value.translation.height) >= 6 {
                                    state = value.translation
                                }
                            }
                            .onChanged { value in
                                let moved = hypot(value.translation.width, value.translation.height)
                                if !isPressing && !longPressFired {
                                    isPressing = true
                                    scheduleLongPress()
                                }
                                if moved >= 6 {
                                    cancelLongPress()
                                    if isQuickMenuOpen {
                                        closeQuickMenu()
                                    }
                                }
                            }
                            .onEnded { value in
                                cancelLongPress()
                                isPressing = false
                                if longPressFired {
                                    longPressFired = false
                                    return
                                }
                                let t = value.translation
                                if hypot(t.width, t.height) < 6 {
                                    toggleQuickMenu()
                                    return
                                }
                                ball.x = min(1, max(0, ball.x + t.width / w))
                                ball.y = min(1, max(0, ball.y + t.height / h))
                            }
                    )
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("快捷菜单球，轻点展开快捷操作，长按打开完整控制")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { toggleQuickMenu() }
                    .accessibilityAction(named: "完整游玩控制") { onOpenFullMenu() }
                    .position(x: ballX, y: ballY)
                    .task(id: "\(drag == nil)-\(isQuickMenuOpen)") {
                        idle = false
                        guard drag == nil, !isQuickMenuOpen else { return }
                        do { try await Task.sleep(for: .seconds(3)) } catch { return }
                        idle = true
                    }
            }
        }
        .onDisappear {
            cancelLongPress()
        }
    }

    private var quickActionBar: some View {
        HStack(spacing: 4) {
            ForEach(quickActions) { action in
                Button {
                    LilaSHaptics.light()
                    closeQuickMenu()
                    action.perform()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: action.systemImage)
                            .font(.system(size: 14, weight: .semibold))
                        Text(action.title)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                    }
                    .foregroundStyle(action.isDestructive ? Color.red.opacity(0.95) : .white)
                    .frame(minWidth: 52, minHeight: 42)
                    .padding(.horizontal, 5)
                    .contentShape(Capsule())
                }
                .buttonStyle(ScalePressButtonStyle(pressedScale: 0.92))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .lilasGlassCapsule(tint: .black.opacity(0.46), interactive: true)
    }

    private func quickBarCenterX(ballX: CGFloat, openToLeft: Bool, containerWidth: CGFloat) -> CGFloat {
        let estWidth = CGFloat(quickActions.count) * 62 + 16
        let halfW = estWidth * 0.5
        let gap: CGFloat = 34 // 24 (ball radius) + 10 spacing
        let preferred = openToLeft ? (ballX - gap - halfW) : (ballX + gap + halfW)
        let minX = halfW + 12
        let maxX = max(minX, containerWidth - halfW - 12)
        return min(maxX, max(minX, preferred))
    }

    private func scheduleLongPress() {
        cancelLongPress()
        longPressFired = false
        longPressTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(380)) } catch { return }
            guard !Task.isCancelled else { return }
            longPressFired = true
            isPressing = false
            isQuickMenuOpen = false
            LilaSHaptics.medium()
            onOpenFullMenu()
        }
    }

    private func cancelLongPress() {
        longPressTask?.cancel()
        longPressTask = nil
    }

    private func toggleQuickMenu() {
        LilaSHaptics.light()
        withAnimation(reduceMotion ? nil : LilaSMotion.snappy) {
            isQuickMenuOpen.toggle()
        }
    }

    private func closeQuickMenu() {
        guard isQuickMenuOpen else { return }
        withAnimation(reduceMotion ? nil : LilaSMotion.snappy) {
            isQuickMenuOpen = false
        }
    }
}
