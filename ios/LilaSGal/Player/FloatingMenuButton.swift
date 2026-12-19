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
    @Environment(\.appLanguage) private var lang
    private var ball = MenuBallState()

    var body: some View {
        VStack(spacing: 12) {
            opacityRow(lang.t("操作时不透明度"), value: ball.$active, range: 0.3...1)
            opacityRow(lang.t("静置 3 秒后不透明度"), value: ball.$idle, range: 0.1...ball.active)
            Divider().opacity(0.24)
            Toggle(lang.t("圆形快捷球显示「快存 / 快读」"), isOn: ball.$showQuickSaveLoad)
                .font(.subheadline)
            Toggle(lang.t("圆形快捷球显示「自动 / 快进」"), isOn: ball.$showAutoSkip)
                .font(.subheadline)
            Divider().opacity(0.24)
            Button(lang.t("恢复右上角位置")) {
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

/// Lightweight draggable floating control ball:
/// - Single tap: cleanly reveals a single inward surrounding arc (adapts orb size so 5–6 actions stay in one
///   cohesive quarter-circle ring around the center ball; dual concentric arcs only for 7+ actions in tight corners)
///   with zero `GlassEffectContainer` morph overhead and zero overlap.
/// - Long press (~0.38s): opens the full in-game control menu sheet.
/// - Drag: freely repositions with normalized coordinates across orientations.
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

    private let centerOrbSize: CGFloat = 46

    private func satelliteOrbSize(for count: Int) -> CGFloat {
        if count <= 4 { return 44 }
        if count == 5 { return 40 }
        return 38
    }

    var body: some View {
        GeometryReader { geo in
            let pad: CGFloat = 34
            let w = max(1, geo.size.width - 2 * pad)
            let h = max(1, geo.size.height - 2 * pad)
            let ballX = pad + min(w, max(0, w * ball.x + (drag?.width ?? 0)))
            let ballY = pad + min(h, max(0, h * ball.y + (drag?.height ?? 0)))

            ZStack {
                if isQuickMenuOpen {
                    // Transparent outside-tap dismiss layer
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            closeQuickMenu()
                        }

                    // Mounted ONLY while open (zero GPU cost while playing)
                    let orbSize = satelliteOrbSize(for: quickActions.count)
                    let iconSize: CGFloat = orbSize >= 44 ? 13.5 : (orbSize >= 40 ? 12.5 : 12.0)
                    let labelSize: CGFloat = orbSize >= 44 ? 9.5 : (orbSize >= 40 ? 8.5 : 8.0)
                    let positions = computeSatellitePositions(
                        ballX: ballX,
                        ballY: ballY,
                        containerSize: geo.size,
                        count: quickActions.count,
                        orbSize: orbSize
                    )
                    ForEach(Array(quickActions.enumerated()), id: \.element.id) { index, action in
                        if index < positions.count {
                            let pt = positions[index]
                            Button {
                                LilaSHaptics.light()
                                closeQuickMenu()
                                action.perform()
                            } label: {
                                VStack(spacing: orbSize >= 44 ? 2 : 1.5) {
                                    Image(systemName: action.systemImage)
                                        .font(.system(size: iconSize, weight: .semibold))
                                    Text(action.title)
                                        .font(.system(size: labelSize, weight: .semibold, design: .rounded))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.72)
                                        .padding(.horizontal, 2)
                                }
                                .foregroundStyle(action.isDestructive ? Color(red: 1.0, green: 0.44, blue: 0.44) : .white)
                                .frame(width: orbSize, height: orbSize)
                                .lilasGlassCircle(
                                    tint: action.isDestructive
                                        ? Color.red.opacity(0.28)
                                        : .black.opacity(0.46),
                                    interactive: true
                                )
                                .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .position(x: pt.x, y: pt.y)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.86)))
                        }
                    }
                }

                // Single lightweight native Liquid Glass center ball (never shifts anchor; zero GlassEffectContainer morphing)
                Image(systemName: isQuickMenuOpen ? "xmark" : "ellipsis")
                    .font(.system(size: isQuickMenuOpen ? 15 : 18, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: centerOrbSize, height: centerOrbSize)
                    .lilasGlassCircle(
                        tint: isQuickMenuOpen
                            ? LilaSTheme.lilac.opacity(0.46)
                            : .black.opacity(0.44),
                        interactive: true
                    )
                    .scaleEffect(isPressing ? 0.92 : 1.0)
                    .contentShape(Circle())
                    .opacity((idle && drag == nil && !isQuickMenuOpen) ? ball.idle : ball.active)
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
                    .accessibilityLabel("悬浮球，轻点展开一圈快捷操作，长按打开完整控制")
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
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isQuickMenuOpen)
        }
        .onDisappear {
            cancelLongPress()
        }
    }

    // MARK: - Collision-Free Inward Arc & Dual-Arc Solver (Anchor Never Moves)

    /// Places `count` circular orbs strictly around the anchored ball `(ballX, ballY)`:
    /// - Screen center -> full 360° circle
    /// - Screen edge -> clean inward semicircular arc
    /// - Screen corner -> clean single surrounding quarter-circle arc for <= 6 orbs (compact orbSize for 5–6 orbs);
    ///   dual concentric inward arcs only when >= 7 orbs cannot fit on a single arc.
    /// Every pair of adjacent orbs stays cleanly separated and fully inside screen bounds.
    private func computeSatellitePositions(
        ballX: CGFloat,
        ballY: CGFloat,
        containerSize: CGSize,
        count: Int,
        orbSize: CGFloat
    ) -> [CGPoint] {
        guard count > 0 else { return [] }

        let edgePad: CGFloat = 6
        let margin: CGFloat = orbSize * 0.5 + edgePad
        let minX = margin
        let maxX = max(minX, containerSize.width - margin)
        let minY = margin
        let maxY = max(minY, containerSize.height - margin)
        let minGap: CGFloat = count <= 4 ? 8 : (count == 5 ? 6.5 : 5.5)
        let minChord: CGFloat = orbSize + minGap

        func validSector(at radius: CGFloat) -> (startDeg: Double, spanDeg: Double) {
            var ok = [Bool](repeating: false, count: 360)
            for d in 0..<360 {
                let rad = Double(d) * .pi / 180.0
                let px = ballX + radius * CGFloat(cos(rad))
                let py = ballY + radius * CGFloat(sin(rad))
                ok[d] = (px >= minX && px <= maxX && py >= minY && py <= maxY)
            }
            if ok.allSatisfy({ $0 }) {
                return (-90.0, 360.0)
            }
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
            return (Double(bestStart % 360), Double(bestLen))
        }

        func placeArc(count n: Int, radius: CGFloat, sector: (startDeg: Double, spanDeg: Double)) -> [CGPoint] {
            guard n > 0 else { return [] }
            var pts: [CGPoint] = []
            pts.reserveCapacity(n)
            if sector.spanDeg >= 359.0 {
                let step = 360.0 / Double(n)
                for i in 0..<n {
                    let rad = (-90.0 + Double(i) * step) * .pi / 180.0
                    pts.append(CGPoint(
                        x: min(maxX, max(minX, ballX + radius * CGFloat(cos(rad)))),
                        y: min(maxY, max(minY, ballY + radius * CGFloat(sin(rad))))
                    ))
                }
            } else if n == 1 {
                let mid = (sector.startDeg + sector.spanDeg * 0.5) * .pi / 180.0
                pts.append(CGPoint(
                    x: min(maxX, max(minX, ballX + radius * CGFloat(cos(mid)))),
                    y: min(maxY, max(minY, ballY + radius * CGFloat(sin(mid))))
                ))
            } else {
                let padDeg = sector.spanDeg > 60 ? 1.5 : 0.0
                let usable = max(12.0, sector.spanDeg - padDeg * 2.0)
                let preferredSpan = Double(n - 1) * (n <= 4 ? 44.0 : 34.0)
                let chosenSpan = min(usable, max(preferredSpan, usable * 0.96))
                let centerDeg = sector.startDeg + sector.spanDeg * 0.5
                let startDeg = centerDeg - chosenSpan * 0.5
                let step = chosenSpan / Double(n - 1)
                for i in 0..<n {
                    let rad = (startDeg + Double(i) * step) * .pi / 180.0
                    pts.append(CGPoint(
                        x: min(maxX, max(minX, ballX + radius * CGFloat(cos(rad)))),
                        y: min(maxY, max(minY, ballY + radius * CGFloat(sin(rad))))
                    ))
                }
            }
            return pts
        }

        func maxFitCount(radius: CGFloat, spanDeg: Double) -> Int {
            guard radius > minChord * 0.5 else { return 1 }
            let stepRad = 2.0 * asin(min(1.0, Double(minChord) / (2.0 * Double(radius))))
            let stepDeg = stepRad * 180.0 / .pi
            if spanDeg >= 359.0 {
                return max(1, Int(floor(360.0 / max(1.0, stepDeg))))
            }
            let padTotal = spanDeg > 60 ? 3.0 : 0.0
            return max(1, Int(floor(max(0.0, spanDeg - padTotal) / max(1.0, stepDeg))) + 1)
        }

        // Try clean single ring / arc first (fits 4, 5, and 6 orbs cleanly in one surrounding arc)
        let singleR: CGFloat = {
            if count <= 4 { return 112 }
            if count == 5 { return 122 }
            if count == 6 { return 136 }
            return 140
        }()
        let maxRatio: CGFloat = count <= 4 ? 0.36 : (count == 5 ? 0.38 : 0.42)
        let probeR: CGFloat = min(singleR, min(containerSize.width, containerSize.height) * maxRatio)
        let baseSector = validSector(at: 74)

        if baseSector.spanDeg >= 359.0 {
            let fullR = max(72.0, minChord / (2.0 * CGFloat(sin(.pi / Double(max(count, 2))))))
            return placeArc(count: count, radius: fullR, sector: baseSector)
        }

        // Single inward arc if all buttons fit cleanly without overlapping
        let singleSector = validSector(at: probeR)
        if maxFitCount(radius: probeR, spanDeg: singleSector.spanDeg) >= count {
            // Shrink radius to the tightest ergonomic arc that preserves minChord separation
            let idealR: CGFloat = {
                guard count > 1 else { return 76 }
                let padTotal = singleSector.spanDeg > 60 ? 3.0 : 0.0
                let usableRad = max(0.35, (singleSector.spanDeg - padTotal) * .pi / 180.0)
                let stepRad = usableRad / Double(count - 1)
                let needed = minChord / max(0.20, 2.0 * CGFloat(sin(stepRad * 0.5)))
                return min(probeR, max(76.0, needed))
            }()
            let finalSector = validSector(at: idealR)
            return placeArc(count: count, radius: idealR, sector: finalSector)
        }

        // Dual concentric inward arcs fallback (only for 7+ orbs in a tight corner)
        let r1: CGFloat = 76
        let r2: CGFloat = min(142, max(r1 + orbSize + 12, min(containerSize.width, containerSize.height) * 0.44))
        let sec1 = validSector(at: r1)
        let sec2 = validSector(at: r2)

        let cap1 = maxFitCount(radius: r1, spanDeg: sec1.spanDeg)
        let innerCount = min(max(2, count / 2), min(cap1, max(1, count - 1)))
        let outerCount = count - innerCount

        var result = placeArc(count: innerCount, radius: r1, sector: sec1)
        result.append(contentsOf: placeArc(count: outerCount, radius: r2, sector: sec2))
        return result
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
