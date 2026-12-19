import Combine
import Foundation
import GameController

/// Native Bluetooth / MFi gamepad adapter (`GCController`) for Visual Novel playback.
/// Supports Xbox, PlayStation DualSense/DualShock, Nintendo Switch Pro, and Backbone controllers:
/// - A / Cross: Advance dialogue (Enter / Primary click)
/// - B / Circle: Right-click / In-game menu / Cancel
/// - X / Square: Quick Save (`F2`) or native core QuickSave
/// - Y / Triangle: Hold to Skip / Fast-Forward (`ControlLeft`)
/// - L1 / D-Pad Up: Scroll up (Backlog history)
/// - R1 / D-Pad Down: Scroll down
/// - D-Pad Left / Right: ArrowLeft / ArrowRight
/// - Menu / Options: Toggle AriaS in-game control menu
@MainActor
final class GamepadInputBridge: ObservableObject {
    @Published private(set) var connectedName: String?

    var onAdvance: (() -> Void)?
    var onSecondaryClick: (() -> Void)?
    var onQuickSave: (() -> Void)?
    var onWheel: ((Double) -> Void)?
    var onKey: ((String, Bool) -> Void)?
    var onToggleMenu: (() -> Void)?

    private var observers: [NSObjectProtocol] = []
    private var attachedControllers: [ObjectIdentifier: GCController] = [:]
    private var heldKeys: Set<String> = []
    private var isStarted = false

    func start() {
        guard !isStarted else { return }
        isStarted = true

        let nc = NotificationCenter.default
        let connectObs = nc.addObserver(
            forName: .GCControllerDidConnect,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self, let ctrl = note.object as? GCController else { return }
            Task { @MainActor in
                self.attach(ctrl)
            }
        }
        let disconnectObs = nc.addObserver(
            forName: .GCControllerDidDisconnect,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self, let ctrl = note.object as? GCController else { return }
            Task { @MainActor in
                self.detach(ctrl)
            }
        }
        observers = [connectObs, disconnectObs]

        for ctrl in GCController.controllers() {
            attach(ctrl)
        }
        refreshConnectedName()
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        for obs in observers {
            NotificationCenter.default.removeObserver(obs)
        }
        observers.removeAll()
        releaseHeldInputs()
        for (_, ctrl) in attachedControllers {
            clearHandlers(on: ctrl)
        }
        attachedControllers.removeAll()
        connectedName = nil
    }

    func releaseHeldInputs() {
        guard !heldKeys.isEmpty else { return }
        let keys = heldKeys
        heldKeys.removeAll()
        for key in keys {
            onKey?(key, false)
        }
    }

    private func sendTrackedKey(_ key: String, pressed: Bool) {
        guard isStarted else { return }
        if pressed {
            heldKeys.insert(key)
        } else {
            heldKeys.remove(key)
        }
        onKey?(key, pressed)
    }

    private func attach(_ ctrl: GCController) {
        guard isStarted else { return }
        let id = ObjectIdentifier(ctrl)
        attachedControllers[id] = ctrl

        if let pad = ctrl.extendedGamepad {
            pad.buttonA.pressedChangedHandler = { [weak self] _, _, pressed in
                guard pressed else { return }
                Task { @MainActor in
                    guard let self, self.isStarted else { return }
                    self.onAdvance?()
                }
            }
            pad.buttonB.pressedChangedHandler = { [weak self] _, _, pressed in
                guard pressed else { return }
                Task { @MainActor in
                    guard let self, self.isStarted else { return }
                    self.onSecondaryClick?()
                }
            }
            pad.buttonX.pressedChangedHandler = { [weak self] _, _, pressed in
                guard pressed else { return }
                Task { @MainActor in
                    guard let self, self.isStarted else { return }
                    self.onQuickSave?()
                }
            }
            pad.buttonY.pressedChangedHandler = { [weak self] _, _, pressed in
                Task { @MainActor in self?.sendTrackedKey("ControlLeft", pressed: pressed) }
            }
            pad.leftShoulder.pressedChangedHandler = { [weak self] _, _, pressed in
                guard pressed else { return }
                Task { @MainActor in
                    guard let self, self.isStarted else { return }
                    self.onWheel?(1.0)
                }
            }
            pad.rightShoulder.pressedChangedHandler = { [weak self] _, _, pressed in
                guard pressed else { return }
                Task { @MainActor in
                    guard let self, self.isStarted else { return }
                    self.onWheel?(-1.0)
                }
            }
            pad.dpad.up.pressedChangedHandler = { [weak self] _, _, pressed in
                guard pressed else { return }
                Task { @MainActor in
                    guard let self, self.isStarted else { return }
                    self.onWheel?(1.0)
                }
            }
            pad.dpad.down.pressedChangedHandler = { [weak self] _, _, pressed in
                guard pressed else { return }
                Task { @MainActor in
                    guard let self, self.isStarted else { return }
                    self.onWheel?(-1.0)
                }
            }
            pad.dpad.left.pressedChangedHandler = { [weak self] _, _, pressed in
                Task { @MainActor in self?.sendTrackedKey("ArrowLeft", pressed: pressed) }
            }
            pad.dpad.right.pressedChangedHandler = { [weak self] _, _, pressed in
                Task { @MainActor in self?.sendTrackedKey("ArrowRight", pressed: pressed) }
            }
            pad.buttonMenu.pressedChangedHandler = { [weak self] _, _, pressed in
                guard pressed else { return }
                Task { @MainActor in
                    guard let self, self.isStarted else { return }
                    self.releaseHeldInputs()
                    self.onToggleMenu?()
                }
            }
        }
        refreshConnectedName()
    }

    private func detach(_ ctrl: GCController) {
        clearHandlers(on: ctrl)
        attachedControllers.removeValue(forKey: ObjectIdentifier(ctrl))
        if attachedControllers.isEmpty {
            releaseHeldInputs()
        }
        refreshConnectedName()
    }

    private func clearHandlers(on ctrl: GCController) {
        guard let pad = ctrl.extendedGamepad else { return }
        pad.buttonA.pressedChangedHandler = nil
        pad.buttonB.pressedChangedHandler = nil
        pad.buttonX.pressedChangedHandler = nil
        pad.buttonY.pressedChangedHandler = nil
        pad.leftShoulder.pressedChangedHandler = nil
        pad.rightShoulder.pressedChangedHandler = nil
        pad.dpad.up.pressedChangedHandler = nil
        pad.dpad.down.pressedChangedHandler = nil
        pad.dpad.left.pressedChangedHandler = nil
        pad.dpad.right.pressedChangedHandler = nil
        pad.buttonMenu.pressedChangedHandler = nil
    }

    private func refreshConnectedName() {
        connectedName = attachedControllers.values.first?.vendorName
            ?? (attachedControllers.isEmpty ? nil : "蓝牙手柄")
    }
}
