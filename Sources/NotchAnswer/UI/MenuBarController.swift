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
@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private let makeContent: () -> NSViewController
    /// Used when the menu-bar icon is hidden (e.g. behind the notch on a full
    /// menu bar), so Settings is always reachable.
    private var settingsWindow: NSWindow?

    init(settings: AppSettings, actions: SettingsActions) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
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

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.toolTip = "NotchAnswer"
        }
        refreshIcon(active: settings.isActive)
    }

    func refreshIcon(active: Bool) {
        let name = active ? "text.viewfinder" : "eye.slash"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "NotchAnswer")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.appearsDisabled = !active
    }

    @objc private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        showPopover(from: sender)
    }

    /// Opens Settings as a regular window. Used for reopen (Finder/Spotlight)
    /// and first-run setup: a window, unlike the transient popover, stays put
    /// when the app wasn't already active, and it works even when the
    /// menu-bar icon is hidden behind the notch. Never used by the hotkey/HUD
    /// path except to open setup when no API key exists.
    func showSettings() {
        if popover.isShown { popover.performClose(nil) }
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: makeContent())
            window.title = "NotchAnswer Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
        settingsWindow?.orderFrontRegardless()
    }

    private func showPopover(from button: NSStatusBarButton) {
        // Settings is an explicit, user-initiated action on our own UI, so
        // activating here is intended (text fields need key focus).
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

}
