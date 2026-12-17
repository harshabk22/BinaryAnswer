import AppKit
import CoreText
import NotchAnswerCore

/// `NotchAnswer --self-test`: runs on-device OCR + the configured provider on
/// two rendered questions (one text-routed, one image-routed), prints a line
/// per case and exits 0 when both succeed. No screen capture, no UI.
enum SelfTest {
    private static let cases: [(name: String, text: String, size: CGSize)] = [
        ("text", "Is the Pacific Ocean the largest ocean on Earth? True or False", CGSize(width: 1400, height: 140)),
        ("image", "7 x 6 = ?", CGSize(width: 600, height: 200)),
        // Long, unlettered options: the answer must be the position letter (C).
        ("options", """
        Which planet is known as the Red Planet?
        The largest gas giant in our solar system, famous for its Great Red Spot
        The planet closest to the Sun, with extreme temperature swings
        The fourth planet from the Sun, whose surface is rich in iron oxide
        The ringed planet that is the sixth from the Sun
        """, CGSize(width: 1700, height: 420)),
    ]

    @MainActor
    static func run(settings: AppSettings) {
        let providerName = settings.provider.rawValue
        let model = settings.currentModel
        let provider: any AnswerProvider
        do {
            provider = try settings.makeProvider()
        } catch {
            finish(["SELFTEST provider=\(providerName) error=\(error)"], ok: false)
            return
        }
        Task {
            let (lines, ok) = await execute(provider: provider, providerName: providerName, model: model)
            finish(lines, ok: ok)
        }
    }

    @concurrent
    private static func execute(provider: any AnswerProvider, providerName: String, model: String) async -> ([String], Bool) {
        var lines = ["SELFTEST provider=\(providerName) model=\(model)"]
        var ok = true
        for testCase in cases {
            guard let image = render(testCase.text, size: testCase.size) else {
                lines.append("SELFTEST case=\(testCase.name) error=render"); ok = false; continue
            }
            do {
                let ocrStart = ContinuousClock.now
                let payload = try await LocalOCRService.makePayload(from: image)
                let ocrMs = CapturePipeline.ms(ContinuousClock.now - ocrStart)
                let route: String = if case .textOnly = payload { "text" } else { "image" }
                let askStart = ContinuousClock.now
                let result = try await provider.answer(for: payload)
                let askMs = CapturePipeline.ms(ContinuousClock.now - askStart)
                lines.append("SELFTEST case=\(testCase.name) route=\(route) ocr=\(ocrMs)ms model=\(askMs)ms answer=\(result.answer) confidence=\(result.confidence.rawValue)")
            } catch {
                ok = false
                lines.append("SELFTEST case=\(testCase.name) error=\(error) code=\(CapturePipeline.shortCode(for: error))")
            }
        }
        return (lines, ok)
    }

    /// `open NotchAnswer.app --args --probe-capture <file>`: one real in-memory
    /// capture of the frontmost window + OCR. Writes only metadata (access,
    /// pixel size, OCR character count, route) to <file> — never the image or
    /// the recognised text — then exits. Launch via `open` so macOS attributes
    /// the Screen Recording check to NotchAnswer itself.
    @MainActor
    static func probeCapture(outputPath: String) {
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let request = CaptureRequest(
            selfPID: ProcessInfo.processInfo.processIdentifier,
            frontmostPID: frontPID,
            fallbackDisplayID: CGMainDisplayID(),
            focusedWindowID: SilentCaptureService.focusedWindow(ofPID: frontPID)?.id
        )
        Task {
            let line = await probe(request)
            try? (line + "\n").write(toFile: outputPath, atomically: true, encoding: .utf8)
            exit(0)
        }
    }

    @concurrent
    private static func probe(_ request: CaptureRequest) async -> String {
        let access = await SilentCaptureService.checkAccess()
        do {
            let image = try await SilentCaptureService().capture(request)
            let size = "\(image.width)x\(image.height)"
            let ocr = try await LocalOCRService.recognizeText(in: image)
            let route = OCRRouting.route(text: ocr.text, averageConfidence: ocr.averageConfidence)
            return "PROBE access=\(access) captured=\(size) ocrChars=\(ocr.text.count) route=\(route)"
        } catch {
            return "PROBE access=\(access) error=\(error)"
        }
    }

    @MainActor
    private static func finish(_ lines: [String], ok: Bool) {
        print(lines.joined(separator: "\n"))
        print(ok ? "SELFTEST PASS" : "SELFTEST FAIL")
        fflush(stdout)
        exit(ok ? 0 : 1)
    }

    private static func render(_ text: String, size: CGSize) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let font = CTFontCreateWithName("Helvetica" as CFString, 44, nil)
        let lines = text.split(separator: "\n")
        for (index, line) in lines.enumerated() {
            let attributed = NSAttributedString(string: String(line), attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
            ])
            let y = lines.count == 1 ? size.height / 2 - 14 : size.height - 60 - CGFloat(index) * 72
            context.textPosition = CGPoint(x: 30, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
        }
        return context.makeImage()
    }
}
