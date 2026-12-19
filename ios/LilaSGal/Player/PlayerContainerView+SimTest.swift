import SwiftUI

#if targetEnvironment(simulator)
extension PlayerContainerView {
    func handleTestPrompt() {
        guard ProcessInfo.processInfo.environment["LILAS_SIM_AUTO_MODAL"] == "1",
              let modal = shinkiSession.activeModal, modal.buttons.count == 1,
              let first = modal.buttons.first, modal.isInformational else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard shinkiSession.activeModal?.id == modal.id else { return }
            shinkiSession.answerModal(buttonId: first.id)
        }
    }

    func handleSimulatorPhaseChange(_ newPhase: EngineSessionPhase) {
        if newPhase == .running && !hasScheduledSimScript {
            hasScheduledSimScript = true
            runSimulatorAutoScriptIfConfigured()
        }
        if newPhase == .running,
           ProcessInfo.processInfo.environment["LILAS_SIM_KEEPALIVE_TEST"] == "1",
           !keptAliveOnceTested {
            keptAliveOnceTested = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                LaunchDiagnostics.log("[DSH-KEEPALIVE-TEST] keep()")
                _ = keepSessionForLater()
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    LaunchDiagnostics.log("[DSH-KEEPALIVE-TEST] adopt()")
                    adoptKeptSessionIfAvailable()
                    LaunchDiagnostics.log("[DSH-KEEPALIVE-TEST] resumed phase=\(shinkiSession.phase)")
                }
            }
        }
        if newPhase == .running, simReopenRemaining > 0,
           let root = resolvedRootURL, let bin = bundledDescriptor?.binaryURL {
            let remaining = simReopenRemaining - 1
            simReopenRemaining = remaining
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                LaunchDiagnostics.log("[DSH-SIM-LOOP] stop() remaining=\(remaining)")
                shinkiSession.stop()
                DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) {
                    LaunchDiagnostics.log("[DSH-SIM-LOOP] restart remaining=\(remaining)")
                    startEngine(binaryURL: bin, rootURL: root,
                                size: CGSize(width: 2622, height: 1206), scale: 3.0)
                }
            }
        }
    }

    func runSimulatorAutoScriptIfConfigured() {
        let env = ProcessInfo.processInfo.environment
        let script = env["LILAS_SIM_AUTO_SCRIPT"] ?? ""
        let autoGame = env["LILAS_SIM_AUTO_GAME"] ?? ""
        guard !script.isEmpty || !autoGame.isEmpty else { return }

        let session = shinkiSession
        let renderer = metalRenderer
        Task { @MainActor in
            let mb0 = LaunchDiagnostics.currentMemoryFootprintMB()
            let src0 = renderer?.sourceSize ?? session.rasterSize
            LaunchDiagnostics.log(String(format: "[SimAuto] started source=%dx%d physFootprint=%.1f MB script=%@", Int(src0.width), Int(src0.height), mb0, script))
            guard !script.isEmpty else { return }

            let steps = script.split(separator: ";").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            for rawStep in steps {
                let parts = rawStep.split(separator: ":").map(String.init)
                guard let cmd = parts.first else { continue }
                switch cmd {
                case "click":
                    guard parts.count >= 4,
                          let delay = Double(parts[1]),
                          let nx = Double(parts[2]),
                          let ny = Double(parts[3]) else { continue }
                    if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                    let sz = (renderer?.sourceSize.width ?? 0) > 0 ? renderer!.sourceSize : (session.rasterSize.width > 0 ? session.rasterSize : CGSize(width: 1280, height: 720))
                    let fp = CGPoint(x: nx * sz.width, y: ny * sz.height)
                    renderer?.wakeHighRefreshRate()
                    session.sendPointerMove(framePixel: fp)
                    session.sendPointerButton(framePixel: fp, secondary: false, pressed: true)
                    try? await Task.sleep(nanoseconds: 55_000_000)
                    session.sendPointerMove(framePixel: fp)
                    session.sendPointerButton(framePixel: fp, secondary: false, pressed: false)
                    let mb = LaunchDiagnostics.currentMemoryFootprintMB()
                    LaunchDiagnostics.log(String(format: "[SimAuto] click (%.3f,%.3f)->(%d,%d) physFootprint=%.1f MB", nx, ny, Int(fp.x), Int(fp.y), mb))

                case "burst":
                    guard parts.count >= 6,
                          let delay = Double(parts[1]),
                          let count = Int(parts[2]),
                          let interval = Double(parts[3]),
                          let nx = Double(parts[4]),
                          let ny = Double(parts[5]) else { continue }
                    if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                    for i in 1...max(1, count) {
                        let sz = (renderer?.sourceSize.width ?? 0) > 0 ? renderer!.sourceSize : (session.rasterSize.width > 0 ? session.rasterSize : CGSize(width: 1280, height: 720))
                        let fp = CGPoint(x: nx * sz.width, y: ny * sz.height)
                        renderer?.wakeHighRefreshRate()
                        session.sendPointerMove(framePixel: fp)
                        session.sendPointerButton(framePixel: fp, secondary: false, pressed: true)
                        try? await Task.sleep(nanoseconds: 45_000_000)
                        session.sendPointerButton(framePixel: fp, secondary: false, pressed: false)
                        if i == 1 || i == count || i % 10 == 0 {
                            let mb = LaunchDiagnostics.currentMemoryFootprintMB()
                            LaunchDiagnostics.log(String(format: "[SimAuto] burst %d/%d physFootprint=%.1f MB", i, count, mb))
                        }
                        if interval > 0.045 {
                            try? await Task.sleep(nanoseconds: UInt64((interval - 0.045) * 1_000_000_000))
                        }
                    }

                case "logmem":
                    guard parts.count >= 3, let delay = Double(parts[1]) else { continue }
                    if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                    let mb = LaunchDiagnostics.currentMemoryFootprintMB()
                    let sz = renderer?.sourceSize ?? session.rasterSize
                    LaunchDiagnostics.log(String(format: "[SimAuto] mem(%@) source=%dx%d physFootprint=%.1f MB", parts[2], Int(sz.width), Int(sz.height), mb))

                default:
                    break
                }
            }
            let mbEnd = LaunchDiagnostics.currentMemoryFootprintMB()
            LaunchDiagnostics.log(String(format: "[SimAuto] done physFootprint=%.1f MB", mbEnd))
        }
    }
}
#endif
