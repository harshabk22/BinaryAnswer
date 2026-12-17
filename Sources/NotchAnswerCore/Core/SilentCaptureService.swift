import CoreGraphics
import Foundation
import os
import ScreenCaptureKit

/// Everything the capture needs from the main thread, gathered at hotkey time.
public struct CaptureRequest: Sendable, Equatable {
    public let selfPID: pid_t
    public let frontmostPID: pid_t?
    /// Display under the mouse, used when no frontmost window qualifies.
    public let fallbackDisplayID: CGDirectDisplayID?
    /// The frontmost app's top (focused) window at press time, from the
    /// window server's front-to-back order. `nil` falls back to the largest.
    public let focusedWindowID: CGWindowID?

    public init(selfPID: pid_t, frontmostPID: pid_t?, fallbackDisplayID: CGDirectDisplayID?,
                focusedWindowID: CGWindowID? = nil) {
        self.selfPID = selfPID
        self.frontmostPID = frontmostPID
        self.fallbackDisplayID = fallbackDisplayID
        self.focusedWindowID = focusedWindowID
    }
}

public enum CaptureError: Error, Sendable, Equatable {
    case permissionDenied
    case noCaptureTarget
}

/// 100% in-memory capture through ScreenCaptureKit.
///
/// Invariants: never writes to disk, never touches `NSPasteboard`, never runs
/// `/usr/sbin/screencapture`, no shutter sound, no screenshot thumbnail.
public struct SilentCaptureService: Sendable {
    public static let maxLongEdge = 1_920
    private static let minimumWindowSide: CGFloat = 64
    private static let log = Logger(subsystem: "com.notchanswer.NotchAnswer", category: "capture")

    public init() {}

    /// Fast, synchronous hint only. `CGPreflightScreenCaptureAccess()` caches
    /// its answer for the life of the process (a grant made while the app runs
    /// is not seen), so never use it to block a capture; use `checkAccess()`.
    public static func hasPermission() -> Bool { CGPreflightScreenCaptureAccess() }

    /// The authoritative check: asks ScreenCaptureKit itself, which is what
    /// actually enforces the Screen Recording permission.
    @concurrent
    public static func checkAccess() async -> Bool {
        do {
            _ = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            return true
        } catch {
            log.notice("screen access check failed: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// Shows the system prompt the first time; afterwards only System Settings can grant.
    @discardableResult
    public static func requestPermission() -> Bool { CGRequestScreenCaptureAccess() }

    /// Clears this app's Screen Recording record so macOS can store a fresh
    /// one for the current code signature. A record made for an older
    /// signature still shows as "on" in System Settings but no longer applies.
    public static func resetPermission() {
        let tccutil = Process()
        tccutil.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        tccutil.arguments = ["reset", "ScreenCapture", Bundle.main.bundleIdentifier ?? "com.notchanswer.NotchAnswer"]
        do {
            try tccutil.run()
            tccutil.waitUntilExit()
            log.notice("tccutil reset ScreenCapture exit=\(tccutil.terminationStatus, privacy: .public)")
        } catch {
            log.error("tccutil reset failed: \(String(describing: error), privacy: .public)")
        }
    }

    static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == SCStreamErrorDomain && nsError.code == SCStreamError.userDeclined.rawValue
    }

    @concurrent
    public func capture(_ request: CaptureRequest) async throws -> CGImage {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        } catch {
            if Self.isPermissionError(error) { throw CaptureError.permissionDenied }
            throw error
        }
        try Task.checkCancellation()

        let filter = try Self.makeFilter(content: content, request: request)
        let configuration = SCStreamConfiguration()
        let size = Self.cappedPixelSize(
            pointSize: filter.contentRect.size,
            scale: CGFloat(filter.pointPixelScale),
            maxLongEdge: Self.maxLongEdge
        )
        configuration.width = size.width
        configuration.height = size.height
        configuration.showsCursor = false
        configuration.scalesToFit = true
        configuration.ignoreShadowsSingleWindow = true
        configuration.capturesAudio = false

        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    // MARK: Target selection

    private static func makeFilter(content: SCShareableContent, request: CaptureRequest) throws -> SCContentFilter {
        if let window = targetWindow(in: content.windows, request: request) {
            log.debug("capturing window of pid \(request.frontmostPID ?? -1, privacy: .public)")
            return SCContentFilter(desktopIndependentWindow: window)
        }

        let display = content.displays.first { $0.displayID == request.fallbackDisplayID }
            ?? content.displays.first
        guard let display else { throw CaptureError.noCaptureTarget }
        let ownApps = content.applications.filter { $0.processID == request.selfPID }
        log.debug("capturing display \(display.displayID, privacy: .public)")
        return SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
    }

    /// The frontmost app's focused window (never our own). ScreenCaptureKit's
    /// window list has no guaranteed order, so the focused window is chosen by
    /// ID from the window server's front-to-back list; the largest qualifying
    /// window is only a fallback.
    static func targetWindow(in windows: [SCWindow], request: CaptureRequest) -> SCWindow? {
        guard let frontPID = request.frontmostPID, frontPID != request.selfPID else { return nil }
        let candidates = windows.filter { window in
            guard let owner = window.owningApplication else { return false }
            return owner.processID == frontPID
                && window.windowLayer == 0
                && window.isOnScreen
                && window.frame.width >= minimumWindowSide
                && window.frame.height >= minimumWindowSide
        }
        if let focusedID = request.focusedWindowID,
           let focused = candidates.first(where: { $0.windowID == focusedID }) {
            return focused
        }
        return candidates.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    /// A window picked at hotkey time: its ID and bounds in global display
    /// coordinates (top-left origin, as the window server reports them).
    public struct FocusedWindow: Sendable, Equatable {
        public let id: CGWindowID
        public let bounds: CGRect
    }

    /// Below this, a window is treated as a bubble or popup (Chrome's
    /// translate/autofill bubbles, extension popups), not the page.
    static let pageWindowMinimum = CGSize(width: 320, height: 200)

    /// The window the user is looking at, read at hotkey time.
    /// `CGWindowListCopyWindowInfo` returns on-screen windows front to back.
    /// Reads only IDs, owners, layers, alpha and bounds.
    public static func focusedWindow(ofPID pid: pid_t?) -> FocusedWindow? {
        guard let pid else { return nil }
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let infos = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        return frontWindow(in: infos, pid: pid)
    }

    /// Pure picker over window-server info (front-to-back order): the front
    /// page-sized window of `pid`; only if it has none, its front window of at
    /// least `minimumWindowSide`.
    static func frontWindow(in infos: [[String: Any]], pid: pid_t) -> FocusedWindow? {
        var firstSmall: FocusedWindow?
        for info in infos {
            guard (info[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) == pid,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width >= minimumWindowSide, bounds.height >= minimumWindowSide,
                  let number = info[kCGWindowNumber as String] as? Int
            else { continue }
            let window = FocusedWindow(id: CGWindowID(number), bounds: bounds)
            if bounds.width >= pageWindowMinimum.width && bounds.height >= pageWindowMinimum.height {
                return window
            }
            if firstSmall == nil { firstSmall = window }
        }
        return firstSmall
    }

    /// The display holding the centre of `bounds` (global, top-left origin).
    public static func displayID(containing bounds: CGRect) -> CGDirectDisplayID? {
        var display: CGDirectDisplayID = 0
        var count: UInt32 = 0
        let centre = CGPoint(x: bounds.midX, y: bounds.midY)
        guard CGGetDisplaysWithPoint(centre, 1, &display, &count) == .success, count > 0 else { return nil }
        return display
    }

    // MARK: Sizing

    /// Pixel size for the capture, aspect-preserving, long edge ≤ `maxLongEdge`
    /// (avoids huge 5K Retina buffers).
    public static func cappedPixelSize(pointSize: CGSize, scale: CGFloat, maxLongEdge: Int) -> (width: Int, height: Int) {
        let effectiveScale = scale > 0 ? scale : 1
        let width = max(1, Int((pointSize.width * effectiveScale).rounded()))
        let height = max(1, Int((pointSize.height * effectiveScale).rounded()))
        return ImageEncoder.scaledSize(width: width, height: height, maxDimension: maxLongEdge)
    }
}
