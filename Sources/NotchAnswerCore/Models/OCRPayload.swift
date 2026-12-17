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

    public static func route(text: String, averageConfidence: Double) -> Route {
        let meaningful = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if meaningful.count >= minimumCharacters && averageConfidence >= minimumConfidence {
            return .text
        }
        return .image
    }
}
