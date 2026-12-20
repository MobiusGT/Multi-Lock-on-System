import Foundation
import GameController
import MultiLockOnSystemKit
import Observation

// MARK: - 12-21b Native GameController Support for Theater QC Mode

/// Strictly scoped `GameController` listener active ONLY while Theater QC Mode is open.
/// Disconnects every `GCExtendedGamepad` handler and notification observer on Theater QC exit
/// and `.terminateLater` app quit. Zero runtime cost when no controller is connected.
@MainActor
@Observable
final class TheaterQCGameControllerService {
    private(set) var isActive: Bool = false
    private(set) var connectedControllerName: String? = nil

    var isConnected: Bool { connectedControllerName != nil }

    static var mappingTooltip: String {
        TheaterQCGameControllerAction.allCases
            .map(\.mappingSummary)
            .joined(separator: "\n")
    }

    @ObservationIgnored private var onAction: (@MainActor (TheaterQCGameControllerAction) -> Void)?
    @ObservationIgnored private var connectObserver: NSObjectProtocol?
    @ObservationIgnored private var disconnectObserver: NSObjectProtocol?
    @ObservationIgnored private var boundControllers: [ObjectIdentifier: GCController] = [:]

    func start(onAction: @escaping @MainActor (TheaterQCGameControllerAction) -> Void) {
        stop()
        self.onAction = onAction
        isActive = true

        let center = NotificationCenter.default
        connectObserver = center.addObserver(
            forName: .GCControllerDidConnect,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isActive else { return }
                self.reconcileConnectedControllers()
            }
        }

        disconnectObserver = center.addObserver(
            forName: .GCControllerDidDisconnect,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isActive else { return }
                self.reconcileConnectedControllers()
            }
        }

        reconcileConnectedControllers()
    }

    private func reconcileConnectedControllers() {
        let current = GCController.controllers()
        let currentIDs = Set(current.map(ObjectIdentifier.init))
        for (id, existing) in boundControllers where !currentIDs.contains(id) {
            clearHandlers(on: existing)
            boundControllers.removeValue(forKey: id)
        }
        for controller in current {
            let key = ObjectIdentifier(controller)
            if boundControllers[key] == nil {
                bind(controller)
            }
        }
        refreshConnectedState()
    }

    func stop() {
        isActive = false
        onAction = nil
        let center = NotificationCenter.default
        if let connectObserver { center.removeObserver(connectObserver) }
        if let disconnectObserver { center.removeObserver(disconnectObserver) }
        connectObserver = nil
        disconnectObserver = nil

        for controller in boundControllers.values {
            clearHandlers(on: controller)
        }
        boundControllers.removeAll()
        connectedControllerName = nil
    }

    private func bind(_ controller: GCController) {
        guard let gamepad = controller.extendedGamepad else { return }
        let key = ObjectIdentifier(controller)
        boundControllers[key] = controller

        func bindButton(_ button: GCControllerButtonInput, input: TheaterQCGamepadInput) {
            button.pressedChangedHandler = { [weak self] _, _, pressed in
                guard pressed else { return }
                let action = TheaterQCEngine.action(for: input)
                Task { @MainActor [weak self] in
                    guard let self, self.isActive else { return }
                    self.onAction?(action)
                }
            }
        }

        bindButton(gamepad.buttonA, input: .buttonA)
        bindButton(gamepad.buttonB, input: .buttonB)
        bindButton(gamepad.buttonX, input: .buttonX)
        bindButton(gamepad.buttonY, input: .buttonY)
        bindButton(gamepad.leftShoulder, input: .leftShoulder)
        bindButton(gamepad.rightShoulder, input: .rightShoulder)
        bindButton(gamepad.dpad.left, input: .dpadLeft)
        bindButton(gamepad.dpad.right, input: .dpadRight)
    }

    private func unbind(_ controller: GCController) {
        clearHandlers(on: controller)
        boundControllers.removeValue(forKey: ObjectIdentifier(controller))
    }

    private func clearHandlers(on controller: GCController) {
        guard let gamepad = controller.extendedGamepad else { return }
        gamepad.buttonA.pressedChangedHandler = nil
        gamepad.buttonB.pressedChangedHandler = nil
        gamepad.buttonX.pressedChangedHandler = nil
        gamepad.buttonY.pressedChangedHandler = nil
        gamepad.leftShoulder.pressedChangedHandler = nil
        gamepad.rightShoulder.pressedChangedHandler = nil
        gamepad.dpad.left.pressedChangedHandler = nil
        gamepad.dpad.right.pressedChangedHandler = nil
    }

    private func refreshConnectedState() {
        let activeGamepad = boundControllers.values.first { $0.extendedGamepad != nil }
        if let activeGamepad {
            let vendor = activeGamepad.vendorName?.trimmingCharacters(in: .whitespacesAndNewlines)
            connectedControllerName = (vendor?.isEmpty == false) ? vendor : "Game Controller"
        } else {
            connectedControllerName = nil
        }
    }
}
