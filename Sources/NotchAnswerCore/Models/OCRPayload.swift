import Foundation

/// What gets sent to the answer provider after local OCR.
public enum OCRPayload: Sendable, Equatable {
    /// OCR was good enough: send text only (~hundreds of tokens, cheapest path).
    case textOnly(String)
    /// Diagram / chart / sparse or low-confidence text: send a downscaled JPEG
    /// plus whatever OCR found as a hint.
    case imageFallback(jpeg: Data, ocrHint: String)
}

/// Cost-control routing heuristic.
public enum OCRRouting {
    public static let minimumCharacters = 25
    public static let minimumConfidence: Double = 0.75

    public enum Route: Sendable, Equatable { case text, image }

    /// - Parameter useVisualCues: `false` for text-only local models: they
    ///   can't read pictures, so only unreadable text sends one.
    public static func route(text: String, averageConfidence: Double, useVisualCues: Bool = true) -> Route {
        let meaningful = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard meaningful.count >= minimumCharacters, averageConfidence >= minimumConfidence else {
            return .image
        }
        // A browser window's tabs and address bar always give enough clean
        // text, so text count alone would never pick the image for a question
        // about a diagram. Visual references send the picture (plus the OCR
        // text as a hint).
        return useVisualCues && mentionsVisual(meaningful) ? .image : .text
    }

    /// Whole-word references to visual content ("paragraph" does not match "graph").
    public static func mentionsVisual(_ text: String) -> Bool {
        // Built per call (a literal; cheap) rather than shared across threads.
        let visualCue = /(?i)\b(diagram|diagrams|figure|figures|fig\.|graph|graphs|chart|charts|image|images|picture|pictures|photo|photos|illustration|illustrated|shown|map|plot|plotted|circuit|drawing|sketch)\b/
        return text.contains(visualCue)
    }
}
