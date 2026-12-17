import AppKit
import NotchAnswerCore
import os

/// Hotkey → cancel previous → one dot → capture → two dots → OCR → provider
/// → answer → auto-hide.
@MainActor
final class CapturePipeline {
    private nonisolated static let log = Logger(subsystem: "com.notchanswer.NotchAnswer", category: "pipeline")
    /// Safety net so a hung request never leaves dots on screen.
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

    func cancel() {
        currentTask?.cancel()
        currentTask = nil
        generation &+= 1
    }

    /// Opens Settings (set by the app delegate).
    var onSetupNeeded: (@MainActor () -> Void)?

    func trigger() {
        cancel()
        let token = generation

        // Snapshot main-thread state at press time (no focus change happens:
        // the hot key never activates this app).
        let request = CaptureRequest(
            selfPID: ProcessInfo.processInfo.processIdentifier,
            frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            fallbackDisplayID: Self.displayIDUnderMouse()
        )
        // In-memory only: building the provider never touches the Keychain.
        let providerResult = Result { try settings.makeProvider() }
        if case .failure(ProviderError.missingAPIKey) = providerResult {
            if settings.hasAPIKey(for: settings.provider) {
                // Stored but not loaded yet (e.g. launch prompt dismissed): load
                // it in the background so the next press works.
                let settings = settings
                Task { await settings.loadAPIKeys() }
            } else {
                // Nothing stored: a new user. Show the `! KEY` badge, then open
                // Settings so they can paste a key.
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(900))
                    self?.onSetupNeeded?()
                }
            }
        }
        let providerName = settings.provider.rawValue
        let autoHide = settings.autoHideSeconds

        // One white dot: capturing.
        hud.show(.capturing, autoHideAfter: Self.workingTimeout)

        currentTask = Task { [weak self, capture] in
            let started = ContinuousClock.now
            let outcome: HUDState
            do {
                let provider = try providerResult.get()
                let payload = try await Self.capturePayload(using: capture, request: request) { [weak self] in
                    // Two white dots: captured, now reading + answering.
                    guard let self, token == self.generation else { return }
                    self.hud.show(.working, autoHideAfter: Self.workingTimeout)
                }
                try Task.checkCancellation()
                let askStarted = ContinuousClock.now
                let result = try await provider.answer(for: payload)
                try Task.checkCancellation()
                Self.log.notice("answer provider=\(providerName, privacy: .public) model=\(Self.ms(ContinuousClock.now - askStarted), privacy: .public)ms total=\(Self.ms(ContinuousClock.now - started), privacy: .public)ms confidence=\(result.confidence.rawValue, privacy: .public) answer=\(result.answer, privacy: .private)")
                outcome = .answer(result.answer, result.confidence)
            } catch {
                if Task.isCancelled || Self.isCancellation(error) { return }
                Self.log.error("pipeline failed provider=\(providerName, privacy: .public): \(String(describing: error), privacy: .public)")
                if case CaptureError.permissionDenied = error {
                    SilentCaptureService.requestPermission()
                }
                outcome = .error(Self.shortCode(for: error))
            }
            guard let self, token == self.generation else { return }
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
        onCaptured: @escaping @MainActor @Sendable () -> Void
    ) async throws -> OCRPayload {
        let captureStarted = ContinuousClock.now
        let image = try await capture.capture(request)
        let captureTime = ContinuousClock.now - captureStarted
        try Task.checkCancellation()
        await onCaptured()

        let ocrStarted = ContinuousClock.now
        let payload = try await LocalOCRService.makePayload(from: image)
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
        case is URLError: return "NET"
        default: return "ERR"
        }
    }
}
