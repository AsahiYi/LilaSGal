import SwiftUI

private struct MenuBallState: DynamicProperty {
    @AppStorage("lilas.ball.x") var x = 1.0
    @AppStorage("lilas.ball.y") var y = 0.0
    @AppStorage("lilas.ball.active") var active = 0.9
    @AppStorage("lilas.ball.idle") var idle = 0.35
    @AppStorage("lilas.ball.quickSaveLoad") var showQuickSaveLoad = false
    @AppStorage("lilas.ball.autoSkip") var showAutoSkip = false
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
            Divider().opacity(0.24)
            Toggle("圆形快捷球显示「快存 / 快读」", isOn: ball.$showQuickSaveLoad)
                .font(.subheadline)
            Toggle("圆形快捷球显示「自动 / 快进」", isOn: ball.$showAutoSkip)
                .font(.subheadline)
            Divider().opacity(0.24)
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

private struct RadialOrbLayout {
    let radius: CGFloat
    let offsets: [CGSize]
}

/// Draggable Liquid Glass floating control ball:
/// - Single tap: silky circular/radial Liquid Glass orb fan-out around the ball (edge-aware 360° solver)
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
    @Namespace private var glassNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let centerOrbSize: CGFloat = 48
    private let satelliteOrbSize: CGFloat = 50

    var body: some View {
        GeometryReader { geo in
            let pad: CGFloat = 34
            let w = max(1, geo.size.width - 2 * pad)
            let h = max(1, geo.size.height - 2 * pad)
            let ballX = pad + min(w, max(0, w * ball.x + (drag?.width ?? 0)))
            let ballY = pad + min(h, max(0, h * ball.y + (drag?.height ?? 0)))
            let radial = computeRadialLayout(
                ballX: ballX,
                ballY: ballY,
                containerSize: geo.size,
                count: quickActions.count
            )

            ZStack {
                // Transparent outside-tap dismiss layer only while radial menu is open
                if isQuickMenuOpen {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            closeQuickMenu()
                        }
                }

                // Subtle circular orbit halo anchoring the radial fan-out
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                LilaSTheme.lilacBright.opacity(0.36),
                                .white.opacity(0.14),
                                LilaSTheme.lilac.opacity(0.24),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.9
                    )
                    .frame(width: radial.radius * 2, height: radial.radius * 2)
                    .scaleEffect(isQuickMenuOpen ? 1.0 : 0.28)
                    .opacity(isQuickMenuOpen ? 1.0 : 0.0)
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.78),
                        value: isQuickMenuOpen
                    )
                    .position(x: ballX, y: ballY)
                    .allowsHitTesting(false)

                // Liquid Glass container so satellite orbs physically bud out of the center sphere on iOS 26
                LilaSGlassGroup(spacing: 32) {
                    ZStack {
                        // Satellite circular orbs (kept mounted so both open & close springs stay 120fps silky)
                        ForEach(Array(quickActions.enumerated()), id: \.element.id) { index, action in
                            let targetOffset = index < radial.offsets.count ? radial.offsets[index] : .zero
                            let staggerDelay: Double = isQuickMenuOpen
                                ? Double(index) * 0.026
                                : Double(max(0, quickActions.count - 1 - index)) * 0.016
                            let springAnim: Animation? = reduceMotion
                                ? nil
                                : (isQuickMenuOpen
                                    ? .spring(response: 0.36, dampingFraction: 0.70).delay(staggerDelay)
                                    : .spring(response: 0.25, dampingFraction: 0.86).delay(staggerDelay))

                            Button {
                                LilaSHaptics.light()
                                closeQuickMenu()
                                action.perform()
                            } label: {
                                VStack(spacing: 2) {
                                    Image(systemName: action.systemImage)
                                        .font(.system(size: 14, weight: .semibold))
                                    Text(action.title)
                                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                .foregroundStyle(action.isDestructive ? Color.red.opacity(0.96) : .white)
                                .frame(width: satelliteOrbSize, height: satelliteOrbSize)
                                .lilasGlassCircle(
                                    tint: action.isDestructive
                                        ? Color.red.opacity(0.24)
                                        : .black.opacity(0.46),
                                    interactive: true
                                )
                                .lilasGlassID("orb-\(action.id)", in: glassNamespace)
                                .contentShape(Circle())
                            }
                            .buttonStyle(ScalePressButtonStyle(pressedScale: 0.90))
                            .offset(
                                x: isQuickMenuOpen ? targetOffset.width : 0,
                                y: isQuickMenuOpen ? targetOffset.height : 0
                            )
                            .scaleEffect(isQuickMenuOpen ? 1.0 : 0.24)
                            .rotationEffect(.degrees(isQuickMenuOpen ? 0 : -18))
                            .opacity(isQuickMenuOpen ? 1.0 : 0.0)
                            .animation(springAnim, value: isQuickMenuOpen)
                            .allowsHitTesting(isQuickMenuOpen)
                            .accessibilityHidden(!isQuickMenuOpen)
                            .position(x: ballX, y: ballY)
                        }

                        // Center floating Liquid Glass sphere
                        Image(systemName: isQuickMenuOpen ? "xmark" : "ellipsis")
                            .font(.system(size: isQuickMenuOpen ? 16 : 19, weight: .bold))
                            .foregroundStyle(.white)
                            .rotationEffect(.degrees(isQuickMenuOpen ? 90 : 0))
                            .animation(
                                reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.72),
                                value: isQuickMenuOpen
                            )
                            .frame(width: centerOrbSize, height: centerOrbSize)
                            .lilasGlassCircle(
                                tint: isQuickMenuOpen ? LilaSTheme.lilac.opacity(0.48) : .black.opacity(0.46),
                                interactive: true
                            )
                            .lilasGlassID("orb-center", in: glassNamespace)
                            .scaleEffect(isPressing ? 0.91 : (isQuickMenuOpen ? 1.03 : 1.0))
                            .animation(
                                reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.72),
                                value: isPressing
                            )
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
                            .accessibilityLabel("圆形悬浮球，轻点圆形展开快捷操作，长按打开完整控制")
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
            }
        }
        .onDisappear {
            cancelLongPress()
        }
    }

    // MARK: - 360° Edge-Aware Circular Arc Solver

    /// Computes a collision-free, edge-safe circular arrangement of `count` satellite orbs around `(ballX, ballY)`:
    /// - Screen center -> symmetric 360° circular ring
    /// - Screen edges -> graceful semicircular fan pointing inward
    /// - Screen corners -> smooth quarter-circle arc curving into the screen with dynamic radius to prevent overlap
    private func computeRadialLayout(
        ballX: CGFloat,
        ballY: CGFloat,
        containerSize: CGSize,
        count: Int
    ) -> RadialOrbLayout {
        guard count > 0 else { return RadialOrbLayout(radius: 82, offsets: []) }

        let margin: CGFloat = satelliteOrbSize * 0.5 + 8
        let minX = margin
        let maxX = max(minX, containerSize.width - margin)
        let minY = margin
        let maxY = max(minY, containerSize.height - margin)

        func validRun(for radius: CGFloat) -> (startDeg: Int, spanDeg: Int) {
            var ok = [Bool](repeating: false, count: 360)
            for d in 0..<360 {
                let rad = Double(d) * .pi / 180.0
                let px = ballX + radius * CGFloat(cos(rad))
                let py = ballY + radius * CGFloat(sin(rad))
                ok[d] = (px >= minX && px <= maxX && py >= minY && py <= maxY)
            }
            if ok.allSatisfy({ $0 }) {
                return (-90, 360)
            }
            // Find longest contiguous run across the circular 0..359 wraparound
            var bestStart = 0
            var bestLen = 0
            var curStart = 0
            var curLen = 0
            for i in 0..<720 {
                if ok[i % 360] {
                    if curLen == 0 { curStart = i }
                    curLen += 1
                    if curLen > bestLen {
                        bestLen = min(curLen, 360)
                        bestStart = curStart
                    }
                } else {
                    curLen = 0
                }
            }
            return (bestStart % 360, bestLen)
        }

        let baseRadius: CGFloat = count >= 6 ? 102 : (count >= 5 ? 92 : 84)
        var radius = baseRadius
        var run = validRun(for: radius)

        if run.spanDeg < 360 && count > 1 {
            let minChord: CGFloat = satelliteOrbSize + 8
            let usableSpan = max(30.0, Double(run.spanDeg) - 6.0)
            let stepRad = (usableSpan / Double(count - 1)) * .pi / 180.0
            let denom = max(0.18, 2.0 * sin(stepRad * 0.5))
            let maxCornerR: CGFloat = count >= 6 ? 142.0 : 118.0
            let neededR = min(maxCornerR, max(baseRadius, minChord / CGFloat(denom)))
            if neededR > radius + 1 {
                radius = neededR
                run = validRun(for: radius)
            }
        }

        var offsets: [CGSize] = []
        offsets.reserveCapacity(count)

        if run.spanDeg >= 360 {
            // Full symmetric circular ring starting at 12 o'clock (-90°)
            let step = 360.0 / Double(count)
            for i in 0..<count {
                let rad = (-90.0 + Double(i) * step) * .pi / 180.0
                offsets.append(CGSize(width: radius * CGFloat(cos(rad)), height: radius * CGFloat(sin(rad))))
            }
        } else if count == 1 {
            let midDeg = Double(run.startDeg) + Double(run.spanDeg) * 0.5
            let rad = midDeg * .pi / 180.0
            offsets.append(CGSize(width: radius * CGFloat(cos(rad)), height: radius * CGFloat(sin(rad))))
        } else {
            // Cap wide arcs to an ergonomic fan (~46° per step) centered inside the open sector
            let padDeg = run.spanDeg > 48 ? 4.0 : 0.0
            let available = max(24.0, Double(run.spanDeg) - padDeg * 2.0)
            let preferredMax = Double(count - 1) * 46.0
            let chosenSpan = min(available, preferredMax)
            let centerDeg = Double(run.startDeg) + Double(run.spanDeg) * 0.5
            let startDeg = centerDeg - chosenSpan * 0.5
            let step = chosenSpan / Double(count - 1)
            for i in 0..<count {
                let rad = (startDeg + Double(i) * step) * .pi / 180.0
                offsets.append(CGSize(width: radius * CGFloat(cos(rad)), height: radius * CGFloat(sin(rad))))
            }
        }

        return RadialOrbLayout(radius: radius, offsets: offsets)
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
        isQuickMenuOpen.toggle()
    }

    private func closeQuickMenu() {
        guard isQuickMenuOpen else { return }
        isQuickMenuOpen = false
    }
}
