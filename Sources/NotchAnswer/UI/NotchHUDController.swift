import AppKit
import NotchAnswerCore
import Observation
import SwiftUI

enum HUDState: Equatable {
    case idle
    /// One white dot: the screen was just captured.
    case capturing
    /// Two white dots: OCR + model are working.
    case working
    case answer(String, AnswerConfidence)
    case error(String)
}

@MainActor
@Observable
final class HUDModel {
    var state: HUDState = .idle
    var pillHeight: CGFloat = NotchGeometry.fallbackPillHeight
    var anchor: NotchGeometry.Anchor = .topCenter
}

/// Owns the single persistent HUD panel (created once at launch, never per
/// hotkey press). Only ever uses `orderFrontRegardless()`; never activates the
/// app or makes the panel key, so the frontmost app keeps focus.
@MainActor
final class NotchHUDController {
    private static let fadeOut: Duration = .milliseconds(260)

    private let model = HUDModel()
    private let panel: NotchHUDPanel
    private var hideTask: Task<Void, Never>?
    private var demoTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private(set) var isVisible = false

    init() {
        panel = NotchHUDPanel(contentRect: NSRect(
            x: 0, y: 0, width: NotchGeometry.panelWidth, height: NotchGeometry.fallbackPillHeight))
        let host = NSHostingView(rootView: NotchHUDView(model: model))
        host.sizingOptions = [] // the panel frame is driven by NotchGeometry, not SwiftUI
        panel.contentView = host

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        observers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.environmentChanged() }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.environmentChanged() }
        })
    }

    // MARK: Public API

    /// Real states (pipeline, errors) always replace a running Test HUD demo.
    func show(_ state: HUDState, autoHideAfter seconds: TimeInterval?) {
        stopDemo()
        present(state, autoHideAfter: seconds)
    }

    private func stopDemo() {
        demoTask?.cancel()
        demoTask = nil
    }

    private func present(_ state: HUDState, autoHideAfter seconds: TimeInterval?) {
        hideTask?.cancel()
        reposition()
        if !isVisible {
            panel.orderFrontRegardless()
            isVisible = true
        }
        withAnimation(.spring(duration: 0.28, bounce: 0.18)) {
            model.state = state
        }
        if let seconds {
            hideTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                self?.hide()
            }
        }
    }

    func hide() {
        stopDemo()
        hideTask?.cancel()
        withAnimation(.easeOut(duration: 0.22)) {
            model.state = .idle
        }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: Self.fadeOut)
            guard !Task.isCancelled, let self, self.model.state == .idle else { return }
            self.panel.orderOut(nil)
            self.isVisible = false
        }
    }

    /// Settings → "Test HUD": one dot → two dots → a dummy answer (no capture/API).
    func runDemo() {
        demoTask?.cancel()
        targetDisplayID = nil // demo follows the mouse, not the last capture
        present(.capturing, autoHideAfter: nil)
        demoTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self?.present(.working, autoHideAfter: nil)
            try? await Task.sleep(for: .milliseconds(1_200))
            guard !Task.isCancelled else { return }
            self?.present(.answer("TRUE", .high), autoHideAfter: 4)
        }
    }

    // MARK: Placement

    private func environmentChanged() {
        guard isVisible else { return }
        reposition()
        panel.orderFrontRegardless()
    }

    /// Anchors beside the camera on notched displays, top-center otherwise.
    /// Display of the captured window, set per hotkey press. `nil` means the
    /// screen under the mouse.
    var targetDisplayID: CGDirectDisplayID?

    private func reposition() {
        let mouse = NSEvent.mouseLocation
        let target = targetDisplayID.flatMap { id in
            NSScreen.screens.first {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
            }
        }
        guard let screen = target
                ?? NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
                ?? NSScreen.main
                ?? NSScreen.screens.first else { return }
        let layout = NotchGeometry.layout(
            screenFrame: screen.frame,
            auxiliaryTopRightArea: screen.auxiliaryTopRightArea
        )
        model.pillHeight = layout.pillHeight
        model.anchor = layout.anchor
        if panel.frame != layout.frame {
            panel.setFrame(layout.frame, display: true)
        }
    }
}
