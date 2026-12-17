import AppKit
import NotchAnswerCore
import os

/// Hotkey → cancel previous → one dot → capture → two dots → OCR → provider
/// → answer → auto-hide.
@MainActor
final class CapturePipeline {
    private nonisolated static let log = Logger(subsystem: "com.notchanswer.NotchAnswer", category: "pipeline")
    /// Safety net so a hung request never leaves dots on screen.
    /// Hard limit for capture + OCR + model, retries included. Past it the
    /// request is cancelled and the pill shows `! TIME`.
    private static let requestDeadline: Duration = .seconds(25)
    /// Backstop only: the deadline above always resolves the pill first.
    private static let workingTimeout: TimeInterval = 30
    private static let errorDisplaySeconds: TimeInterval = 2

    private let settings: AppSettings
    private let hud: NotchHUDController
    private let capture = SilentCaptureService()

    private var currentTask: Task<Void, Never>?
    private var generation: UInt64 = 0

    init(settings: AppSettings, hud: NotchHUDController) {
        self.settings = settings
        self.hud = hud
    }

    /// - Parameter hideHUD: also clear the pill (pausing): a cancelled task
    ///   exits silently, so its dots would otherwise linger until timeout.
    func cancel(hideHUD: Bool = false) {
        currentTask?.cancel()
        currentTask = nil
        generation &+= 1
        if hideHUD { hud.hide() }
    }

    func trigger() {
        cancel()
        let token = generation

        // Snapshot main-thread state at press time (no focus change happens:
        // the hot key never activates this app).
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let focused = SilentCaptureService.focusedWindow(ofPID: frontPID)
        // The pill and any display fallback follow the captured window's
        // display, not wherever the mouse happens to be.
        let displayID = focused.flatMap { SilentCaptureService.displayID(containing: $0.bounds) }
            ?? Self.displayIDUnderMouse()
        let request = CaptureRequest(
            selfPID: ProcessInfo.processInfo.processIdentifier,
            frontmostPID: frontPID,
            fallbackDisplayID: displayID,
            focusedWindowID: focused?.id
        )
        // In-memory only: building the provider never touches the Keychain.
        // The hotkey path is strictly non-interactive: it never shows a system
        // dialog (Keychain unlock, permission prompt) or a window. Problems
        // show as a pill code; Settings handles unlocking and permissions.
        let providerResult = Result { try settings.makeProvider() }
        let providerName = settings.provider.rawValue
        // Local Ollama models are often text-only: send them a picture only
        // when the text itself is unreadable, not for "see the diagram" cues.
        let useVisualCues = settings.provider != .ollama
        let autoHide = settings.autoHideSeconds

        // One white dot: capturing.
        hud.targetDisplayID = displayID
        hud.show(.capturing, autoHideAfter: Self.workingTimeout)

        currentTask = Task { [weak self, capture] in
            let started = ContinuousClock.now
            let outcome: HUDState
            do {
                let provider = try providerResult.get()
                let onCaptured: @MainActor @Sendable () -> Void = { [weak self] in
                    // Two white dots: captured, now reading + answering.
                    guard let self, token == self.generation else { return }
                    self.hud.show(.working, autoHideAfter: Self.workingTimeout)
                }
                let result = try await Deadline.run(within: Self.requestDeadline) {
                    let payload = try await Self.capturePayload(
                        using: capture, request: request, useVisualCues: useVisualCues,
                        onCaptured: onCaptured
                    )
                    try Task.checkCancellation()
                    let askStarted = ContinuousClock.now
                    let result = try await provider.answer(for: payload)
                    try Task.checkCancellation()
                    Self.log.notice("answer provider=\(providerName, privacy: .public) model=\(Self.ms(ContinuousClock.now - askStarted), privacy: .public)ms total=\(Self.ms(ContinuousClock.now - started), privacy: .public)ms confidence=\(result.confidence.rawValue, privacy: .public) answer=\(result.answer, privacy: .private)")
                    return result
                }
                outcome = .answer(result.answer, result.confidence)
            } catch {
                if Task.isCancelled || Self.isCancellation(error) { return }
                Self.log.error("pipeline failed provider=\(providerName, privacy: .public): \(String(describing: error), privacy: .public)")
                outcome = .error(Self.shortCode(for: error))
            }
            guard let self, token == self.generation else { return }
            if case .answer(let text, let confidence) = outcome {
                self.settings.lastAnswer = LastAnswer(text: text, confidence: confidence)
            }
            switch outcome {
            case .error:
                self.hud.show(outcome, autoHideAfter: Self.errorDisplaySeconds)
            default:
                self.hud.show(outcome, autoHideAfter: autoHide)
            }
        }
    }

    /// Runs off the main actor. The `CGImage` lives only inside this scope and
    /// is released as soon as the OCR payload exists.
    @concurrent
    private nonisolated static func capturePayload(
        using capture: SilentCaptureService,
        request: CaptureRequest,
        useVisualCues: Bool,
        onCaptured: @escaping @MainActor @Sendable () -> Void
    ) async throws -> OCRPayload {
        let captureStarted = ContinuousClock.now
        let image = try await capture.capture(request)
        let captureTime = ContinuousClock.now - captureStarted
        try Task.checkCancellation()
        await onCaptured()

        let ocrStarted = ContinuousClock.now
        let payload = try await LocalOCRService.makePayload(from: image, useVisualCues: useVisualCues)
        let route: String
        switch payload {
        case .textOnly: route = "text"
        case .imageFallback(let jpeg, _): route = "image(\(jpeg.count / 1024)KB)"
        }
        log.notice("captured \(image.width, privacy: .public)x\(image.height, privacy: .public) capture=\(ms(captureTime), privacy: .public)ms ocr=\(ms(ContinuousClock.now - ocrStarted), privacy: .public)ms route=\(route, privacy: .public)")
        return payload
    }

    nonisolated static func ms(_ duration: Duration) -> Int {
        let parts = duration.components
        return Int(parts.seconds * 1_000 + parts.attoseconds / 1_000_000_000_000_000)
    }

    private static func displayIDUnderMouse() -> CGDirectDisplayID? {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return number.map { CGDirectDisplayID($0.uint32Value) }
    }

    private nonisolated static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }

    /// Compact code shown in the pill after `!`.
    nonisolated static func shortCode(for error: Error) -> String {
        switch error {
        case CaptureError.permissionDenied: return "REC"
        case CaptureError.noCaptureTarget: return "WIN"
        case OCRError.encodingFailed: return "IMG"
        case ProviderError.missingAPIKey: return "KEY"
        case ProviderError.invalidEndpoint: return "URL"
        case ProviderError.http(let status, _):
            switch status {
            case 401, 403: return "KEY"
            case 429: return "RATE"
            default: return status >= 500 ? "SRV" : "API"
            }
        case ProviderError.emptyResponse, ProviderError.unparseable: return "???"
        case is Deadline.TimedOut: return "TIME"
        case is URLError: return "NET"
        default: return "ERR"
        }
    }
}
