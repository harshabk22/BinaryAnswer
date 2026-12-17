import AppKit
import NotchAnswerCore
import os

@main
struct NotchAnswerMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // Accessory agent: no Dock icon, no ⌘Tab entry (LSUIElement in Info.plist
        // covers the bundled app; this also covers `swift run`).
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let log = Logger(subsystem: "com.notchanswer.NotchAnswer", category: "app")

    private var settings: AppSettings!
    private var hud: NotchHUDController!
    private var pipeline: CapturePipeline!
    private var hotKeys: GlobalHotKeyManager!
    private var menuBar: MenuBarController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings = AppSettings()
        if CommandLine.arguments.contains("--self-test") {
            // Headless check of OCR + provider; registers no hot key or UI.
            let settings = settings!
            Task {
                await settings.loadAPIKeys()
                SelfTest.run(settings: settings)
            }
            return
        }
        if let index = CommandLine.arguments.firstIndex(of: "--probe-capture"),
           CommandLine.arguments.indices.contains(index + 1) {
            SelfTest.probeCapture(outputPath: CommandLine.arguments[index + 1])
            return
        }
        if AppLocation.offerMoveToApplicationsIfNeeded() { return }
        hud = NotchHUDController()
        pipeline = CapturePipeline(settings: settings, hud: hud)
        hotKeys = GlobalHotKeyManager { [weak self] in
            self?.pipeline.trigger()
        }
        menuBar = MenuBarController(
            settings: settings,
            actions: SettingsActions(
                applyHotKey: { [weak self] in self?.applyHotKey() },
                testHUD: { [weak self] in self?.hud.runDemo() },
                fixScreenAccess: { Self.fixScreenAccess() },
                restart: { Self.relaunch() },
                quit: { NSApp.terminate(nil) }
            )
        )
        pipeline.onSetupNeeded = { [weak self] in self?.menuBar.showSettings() }
        applyHotKey()
        Task.detached(priority: .utility) { await LocalOCRService.warmUp() }
        // Load API keys into memory once, off the main thread, so the hot key
        // never touches the Keychain (and never shows a password prompt).
        let settings = settings!
        Task { await settings.loadAPIKeys() }

        // `open NotchAnswer.app --args --demo-hud` shows the HUD cycle once
        // (placement check without capture or API calls).
        if CommandLine.arguments.contains("--demo-hud") {
            hud.runDemo()
        }

        // First launch: surface the Screen Recording prompt once, up front.
        Task {
            let granted = await SilentCaptureService.checkAccess()
            Self.log.notice("screen recording access at launch: \(granted, privacy: .public)")
            if !granted { SilentCaptureService.requestPermission() }
            // First run (or nothing configured yet): open Settings so a new
            // user sees where to paste a key and what the hotkey is.
            if !granted || self.needsSetup {
                try? await Task.sleep(for: .milliseconds(600))
                self.menuBar.showSettings()
            }
        }
    }

    /// Finder/Spotlight "open" on the running app: show Settings (the
    /// menu-bar icon may be hidden behind the notch).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        menuBar?.showSettings()
        return false
    }

    private var needsSetup: Bool {
        settings.provider.usesAPIKey && !settings.hasAPIKey(for: settings.provider)
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeys?.disable()
        pipeline?.cancel()
    }

    /// Removes this app's (possibly stale) Screen Recording record, requests a
    /// fresh one for the current signature, and opens the settings pane.
    static func fixScreenAccess() {
        SilentCaptureService.resetPermission()
        SilentCaptureService.requestPermission()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Relaunches the bundle: a Screen Recording grant takes effect only in a
    /// new process.
    static func relaunch() {
        AppLocation.relaunch(at: Bundle.main.bundleURL)
    }

    private func applyHotKey() {
        if settings.isActive {
            do {
                try hotKeys.enable(settings.hotKey.combo)
                Self.log.notice("hot key \(self.settings.hotKey.displayName, privacy: .public) registered")
            } catch {
                Self.log.error("hot key registration failed: \(String(describing: error), privacy: .public)")
                hud.show(.error("KEY"), autoHideAfter: 2)
            }
        } else {
            hotKeys.disable()
            pipeline.cancel()
        }
        menuBar.refreshIcon(active: settings.isActive && hotKeys.isEnabled)
    }
}
