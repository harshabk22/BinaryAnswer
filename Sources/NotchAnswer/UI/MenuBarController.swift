import AppKit
import NotchAnswerCore
import SwiftUI

struct SettingsActions {
    let applyHotKey: @MainActor () -> Void
    let testHUD: @MainActor () -> Void
    /// Clears a stale Screen Recording record, asks again, opens System Settings.
    let fixScreenAccess: @MainActor () -> Void
    /// Quits and reopens the app (macOS applies a new grant only after relaunch).
    let restart: @MainActor () -> Void
    let quit: @MainActor () -> Void
}

/// Status-bar icon + settings popover.
///
/// The popover dismisses itself like a system menu: a click anywhere outside
/// it, Esc, or 4 s without interaction while the pointer is elsewhere. It
/// never closes while the pointer is over it or you are typing. (A
/// `.transient` popover alone only closes when the app resigns active, which
/// never happens if macOS declined the activation request.)
@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    static let idleDismissDelay: Duration = .seconds(4)
    /// Resting opacity of the popover; full opacity while the pointer is on it.
    static let restingAlpha: CGFloat = 0.88

    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private var outsideClickMonitor: Any?
    private var localEventMonitor: Any?
    private var idleTask: Task<Void, Never>?
    /// A Picker/NSMenu from the popover is open (it extends outside the
    /// popover, so the pointer check alone would close it mid-selection).
    private var menuIsOpen = false
    /// When the outside-click monitor last closed the popover. On macOS 27 a
    /// click on our own status item can arrive as an "outside" click first;
    /// the icon's action right after must not reopen what it just closed.
    private var lastOutsideClose: ContinuousClock.Instant?
    static let reopenGuard: Duration = .milliseconds(350)
    private let makeContent: () -> NSViewController
    /// Used when the menu-bar icon is hidden (e.g. behind the notch on a full
    /// menu bar), so Settings is always reachable.
    private var settingsWindow: NSWindow?

    init(settings: AppSettings, actions: SettingsActions) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "NotchAnswerStatusItem"
        makeContent = {
            NSHostingController(
                rootView: SettingsPopoverView(settings: settings, state: SettingsViewState(), actions: actions)
            )
        }
        super.init()

        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = makeContent()
        popover.delegate = self

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.toolTip = "Binary"
        }
        refreshIcon(active: settings.isActive)
    }

    func refreshIcon(active: Bool) {
        let image = Self.makeBinaryMenuIcon()
        image.isTemplate = true
        image.accessibilityDescription = "Binary"
        statusItem.button?.image = image
        statusItem.button?.appearsDisabled = !active
    }

    /// Minimal template "0/1" symbol rendered as vector strokes for the menu bar.
    private static func makeBinaryMenuIcon() -> NSImage {
        let size = NSSize(width: 24, height: 16)
        return NSImage(size: size, flipped: false) { _ in
            NSColor.black.setStroke()
            let width: CGFloat = 1.65

            // "0"
            let zero = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 3.0, width: 6.2, height: 10.0),
                                    xRadius: 3.1, yRadius: 3.1)
            zero.lineWidth = width
            zero.stroke()

            // "/"
            let slash = NSBezierPath()
            slash.lineWidth = width
            slash.lineCapStyle = .round
            slash.move(to: NSPoint(x: 10.0, y: 2.2))
            slash.line(to: NSPoint(x: 13.8, y: 13.8))
            slash.stroke()

            // "1"
            let one = NSBezierPath()
            one.lineWidth = width
            one.lineCapStyle = .round
            one.lineJoinStyle = .round
            one.move(to: NSPoint(x: 16.8, y: 10.8))
            one.line(to: NSPoint(x: 19.6, y: 13.0))
            one.line(to: NSPoint(x: 19.6, y: 3.0))
            one.stroke()
            return true
        }
    }

    @objc private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        if let closed = lastOutsideClose, ContinuousClock.now - closed < Self.reopenGuard {
            // This click already closed the popover via the outside-click path.
            lastOutsideClose = nil
            return
        }
        showPopover(from: sender)
    }

    /// Opens Settings as a regular window. Used for reopen (Finder/Spotlight)
    /// and first-run setup: a window, unlike the transient popover, stays put
    /// when the app wasn't already active, and it works even when the
    /// menu-bar icon is hidden behind the notch. Never called from the
    /// hotkey/HUD path, which must not take focus.
    func showSettings() {
        if popover.isShown { popover.performClose(nil) }
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: makeContent())
            window.title = "Binary Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
        settingsWindow?.orderFrontRegardless()
        installWindowEscMonitor()
    }

    private var windowEscMonitor: Any?

    /// Esc closes the Settings window (it stays open otherwise: first-run
    /// setup may involve fetching a key from a browser).
    private func installWindowEscMonitor() {
        guard windowEscMonitor == nil else { return }
        windowEscMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let isEsc = event.keyCode == 53
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard isEsc, let window = self?.settingsWindow, window.isKeyWindow else { return false }
                window.performClose(nil)
                return true
            }
            return consumed ? nil : event
        }
    }

    private func showPopover(from button: NSStatusBarButton) {
        // Settings is an explicit, user-initiated action on our own UI, so
        // activating here is intended (text fields need key focus).
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if let window = popover.contentViewController?.view.window {
            window.acceptsMouseMovedEvents = true
            window.alphaValue = Self.restingAlpha
            window.makeKey()
        }
    }

    // MARK: Auto-dismiss

    func popoverDidShow(_ notification: Notification) {
        startDismissWatch()
    }

    func popoverDidClose(_ notification: Notification) {
        stopDismissWatch()
    }

    private func startDismissWatch() {
        stopDismissWatch()
        // Passive observation of clicks in other apps, only while the popover
        // is open (no Accessibility permission, no event tap, events are not
        // altered or consumed).
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.popover.isShown else { return }
                self.lastOutsideClose = .now
                self.closePopover()
            }
        }
        // Our own events: Esc closes; any interaction restarts the idle timer.
        localEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel, .leftMouseDragged]
        ) { [weak self] event in
            let isEsc = event.type == .keyDown && event.keyCode == 53
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self else { return false }
                if isEsc {
                    self.closeAnySettings()
                    return true
                }
                self.noteInteraction()
                return false
            }
            return consumed ? nil : event
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(appResignedActive),
                           name: NSApplication.didResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(menuBeganTracking),
                           name: NSMenu.didBeginTrackingNotification, object: nil)
        center.addObserver(self, selector: #selector(menuEndedTracking),
                           name: NSMenu.didEndTrackingNotification, object: nil)
        menuIsOpen = false
        noteInteraction()
    }

    @objc private func menuBeganTracking() {
        menuIsOpen = true
    }

    @objc private func menuEndedTracking() {
        menuIsOpen = false
        noteInteraction() // fresh 4 s after the menu closes
    }

    private func stopDismissWatch() {
        idleTask?.cancel()
        idleTask = nil
        if let monitor = outsideClickMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = localEventMonitor { NSEvent.removeMonitor(monitor) }
        outsideClickMonitor = nil
        localEventMonitor = nil
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSApplication.didResignActiveNotification, object: nil)
        center.removeObserver(self, name: NSMenu.didBeginTrackingNotification, object: nil)
        center.removeObserver(self, name: NSMenu.didEndTrackingNotification, object: nil)
        menuIsOpen = false
    }

    /// Restarts the 4 s countdown and updates the hover opacity.
    private func noteInteraction() {
        updateHoverAlpha()
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.idleDismissDelay)
                guard !Task.isCancelled, let self else { return }
                self.updateHoverAlpha()
                // Never vanish under the pointer or with a menu open.
                if self.pointerIsOverPopover || self.menuIsOpen { continue }
                self.closePopover()
                return
            }
        }
    }

    private var pointerIsOverPopover: Bool {
        guard let frame = popover.contentViewController?.view.window?.frame else { return false }
        return frame.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation)
    }

    private func updateHoverAlpha() {
        guard let window = popover.contentViewController?.view.window else { return }
        let target = pointerIsOverPopover ? 1.0 : Self.restingAlpha
        guard window.alphaValue != target else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            window.animator().alphaValue = target
        }
    }

    @objc private func appResignedActive() {
        guard !menuIsOpen else { return }
        closePopover()
    }

    private func closePopover() {
        guard popover.isShown else { return }
        popover.performClose(nil)
    }

    /// Esc: close the popover, or the Settings window if that is in front.
    private func closeAnySettings() {
        if popover.isShown {
            closePopover()
        } else if let window = settingsWindow, window.isKeyWindow {
            window.performClose(nil)
        }
    }

}
