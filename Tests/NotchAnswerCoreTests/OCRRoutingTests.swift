import CoreGraphics
import CoreText
import ImageIO
import Foundation
import Testing
@testable import NotchAnswerCore

@Suite("OCR payload routing")
struct OCRRoutingTests {
    @Test func longHighConfidenceTextRoutesToTextOnly() {
        let text = "Is the Pacific the largest ocean on Earth? True or False"
        #expect(OCRRouting.route(text: text, averageConfidence: 0.93) == .text)
    }

    @Test func shortTextRoutesToImage() {
        #expect(OCRRouting.route(text: "x² + 1", averageConfidence: 0.99) == .image)
    }

    @Test func lowConfidenceRoutesToImage() {
        let text = "Which of the following graphs shows exponential growth?"
        #expect(OCRRouting.route(text: text, averageConfidence: 0.5) == .image)
    }

    @Test func emptyRoutesToImage() {
        #expect(OCRRouting.route(text: "   \n ", averageConfidence: 1) == .image)
    }

    /// Browser chrome always gives enough clean text; a question about a
    /// diagram must still get the picture.
    @Test(arguments: [
        "Google Chrome  Quiz 4  Which resistor in the circuit carries the most current?",
        "Refer to the diagram below. Which label marks the mitochondria?",
        "Based on the graph, in which year were sales highest?",
        "What does Fig. 3 show about the reaction rate?",
        "Look at the IMAGE and pick the matching option",
    ])
    func visualReferencesRouteToImage(text: String) {
        #expect(OCRRouting.route(text: text, averageConfidence: 0.95) == .image)
    }

    @Test(arguments: [
        "Read the paragraph and choose the best title for it",
        "Which treaty ended the war? Select one option below",
        "Is the Pacific Ocean the largest ocean on Earth? True or False",
    ])
    func plainTextQuestionsStayText(text: String) {
        #expect(OCRRouting.route(text: text, averageConfidence: 0.95) == .text)
    }

    @Test func textOnlyModelsIgnoreVisualCues() {
        let text = "Refer to the diagram below. Which label marks the mitochondria?"
        #expect(OCRRouting.route(text: text, averageConfidence: 0.95, useVisualCues: false) == .text)
        // Unreadable text still sends the picture.
        #expect(OCRRouting.route(text: "x² + 1", averageConfidence: 0.99, useVisualCues: false) == .image)
    }

    @Test func thresholdsAreInclusive() {
        let exactly25 = String(repeating: "a", count: 25)
        #expect(OCRRouting.route(text: exactly25, averageConfidence: 0.75) == .text)
        #expect(OCRRouting.route(text: String(exactly25.dropLast()), averageConfidence: 0.75) == .image)
        #expect(OCRRouting.route(text: exactly25, averageConfidence: 0.7499) == .image)
    }

    @Test func whitespacePaddingDoesNotCountTowardLength() {
        let padded = "   short text   " + String(repeating: " ", count: 30)
        #expect(OCRRouting.route(text: padded, averageConfidence: 0.99) == .image)
    }

    @Test func readingOrderIsTopToBottomThenLeftToRight() {
        typealias Line = LocalOCRService.OCRLine
        // Vision coordinates: origin bottom-left, so higher y = higher on screen.
        let lines = [
            Line(text: "C) Mars", confidence: 0.9, box: CGRect(x: 0.1, y: 0.20, width: 0.2, height: 0.05)),
            Line(text: "Question 1:", confidence: 0.9, box: CGRect(x: 0.1, y: 0.80, width: 0.3, height: 0.05)),
            Line(text: "B) Venus", confidence: 0.9, box: CGRect(x: 0.6, y: 0.40, width: 0.2, height: 0.05)),
            Line(text: "A) Earth", confidence: 0.9, box: CGRect(x: 0.1, y: 0.41, width: 0.2, height: 0.05)),
        ]
        let result = LocalOCRService.assemble(lines)
        #expect(result.text == "Question 1:\nA) Earth B) Venus\nC) Mars")
    }

    @Test func confidenceIsCharacterWeighted() {
        typealias Line = LocalOCRService.OCRLine
        let lines = [
            Line(text: String(repeating: "a", count: 30), confidence: 1.0, box: CGRect(x: 0, y: 0.9, width: 1, height: 0.05)),
            Line(text: String(repeating: "b", count: 10), confidence: 0.0, box: CGRect(x: 0, y: 0.1, width: 1, height: 0.05)),
        ]
        #expect(abs(LocalOCRService.assemble(lines).averageConfidence - 0.75) < 1e-9)
        #expect(LocalOCRService.assemble([]).averageConfidence == 0)
    }

    @Test func endToEndPayloadFromRenderedText() async throws {
        let image = try #require(Self.renderText("Is water wet? Answer true or false please.", size: CGSize(width: 900, height: 120)))
        let payload = try await LocalOCRService.makePayload(from: image)
        guard case .textOnly(let text) = payload else {
            Issue.record("expected textOnly, got \(payload)")
            return
        }
        #expect(text.lowercased().contains("water"))
    }

    @Test func blankImageFallsBackToDownscaledJPEG() async throws {
        let image = try #require(Self.renderText("", size: CGSize(width: 3000, height: 1500)))
        let payload = try await LocalOCRService.makePayload(from: image)
        guard case .imageFallback(let jpeg, _) = payload else {
            Issue.record("expected imageFallback, got \(payload)")
            return
        }
        #expect(jpeg.starts(with: [0xFF, 0xD8]))
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(max(decoded.width, decoded.height) == 1024)
        #expect(decoded.width == 1024 && decoded.height == 512)
    }

    static func renderText(_ text: String, size: CGSize) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        if !text.isEmpty {
            let font = CTFontCreateWithName("Helvetica" as CFString, 40, nil)
            let attributed = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1),
            ])
            let line = CTLineCreateWithAttributedString(attributed)
            context.textPosition = CGPoint(x: 20, y: size.height / 2 - 12)
            CTLineDraw(line, context)
        }
        return context.makeImage()
    }
}
