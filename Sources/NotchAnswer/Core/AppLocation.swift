import AppKit
import os

/// Standard "move to Applications" check for direct-download apps.
///
/// Run from Downloads (or a quarantined folder), macOS starts the app from a
/// randomised read-only "App Translocation" path; Launch at login and the
/// Screen Recording grant then don't stick. Offering to move it once fixes that.
@MainActor
enum AppLocation {
    private static let log = Logger(subsystem: "com.notchanswer.NotchAnswer", category: "location")
    private static let declinedKey = "declinedMoveToApplications"

    static var bundleURL: URL { Bundle.main.bundleURL.resolvingSymlinksInPath() }

    static var isInApplicationsFolder: Bool {
        let path = bundleURL.path
        let userApps = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications").path
        return path.hasPrefix("/Applications/") || path.hasPrefix(userApps + "/")
    }

    static var isTranslocated: Bool { bundleURL.path.contains("/AppTranslocation/") }

    /// Returns `true` when the app is relaunching from /Applications (the
    /// caller should stop launching).
    static func offerMoveToApplicationsIfNeeded() -> Bool {
        guard bundleURL.pathExtension == "app", !isInApplicationsFolder else { return false }
        guard !UserDefaults.standard.bool(forKey: declinedKey) || isTranslocated else { return false }

        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Move Binary to your Applications folder?"
        alert.informativeText = "Binary is running from \(isTranslocated ? "a temporary location" : bundleURL.deletingLastPathComponent().path). From Applications, macOS keeps its Screen Recording permission and it can open at login."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else {
            UserDefaults.standard.set(true, forKey: declinedKey)
            return false
        }

        let destination = URL(fileURLWithPath: "/Applications/\(bundleURL.lastPathComponent)")
        let fileManager = FileManager.default
        do {
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.trashItem(at: destination, resultingItemURL: nil)
            }
            try fileManager.copyItem(at: bundleURL, to: destination)
        } catch {
            log.error("move to Applications failed: \(String(describing: error), privacy: .public)")
            let failure = NSAlert()
            failure.messageText = "Couldn't move Binary"
            failure.informativeText = "Drag \(bundleURL.lastPathComponent) into Applications in Finder, then open it from there.\n\n\(error.localizedDescription)"
            failure.runModal()
            return false
        }
        // The original copy (not a translocated one, which is read-only) can go.
        if !isTranslocated {
            try? fileManager.trashItem(at: bundleURL, resultingItemURL: nil)
        }
        relaunch(at: destination)
        return true
    }

    /// Opens the bundle at `url` after this process exits.
    static func relaunch(at url: URL) {
        let reopen = Process()
        reopen.executableURL = URL(fileURLWithPath: "/bin/sh")
        reopen.arguments = ["-c", "sleep 0.7; /usr/bin/open \"$0\"", url.path]
        do {
            try reopen.run()
        } catch {
            log.error("relaunch failed: \(String(describing: error), privacy: .public)")
            return
        }
        NSApp.terminate(nil)
    }
}
