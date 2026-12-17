import CoreGraphics
import Foundation
import os
import Vision

public struct OCRResult: Sendable, Equatable {
    public let text: String
    /// Character-weighted mean of per-line confidence, 0...1.
    public let averageConfidence: Double
}

public enum OCRError: Error, Sendable {
    case encodingFailed
}

/// On-device text recognition (Apple Vision) + cost routing.
public enum LocalOCRService {
    public static let maxPromptCharacters = 6_000
    public static let fallbackMaxDimension = 1_024
    public static let fallbackJPEGQuality = 0.7

    private static let log = Logger(subsystem: "com.notchanswer.NotchAnswer", category: "ocr")

    /// OCR + routing. The caller should drop its `CGImage` reference once this returns.
    @concurrent
    public static func makePayload(from image: CGImage, useVisualCues: Bool = true) async throws -> OCRPayload {
        let ocr = try await recognizeText(in: image)
        try Task.checkCancellation()
        let text = String(ocr.text.prefix(maxPromptCharacters))
        let route = OCRRouting.route(text: text, averageConfidence: ocr.averageConfidence,
                                     useVisualCues: useVisualCues)
        log.debug("OCR chars=\(text.count, privacy: .public) conf=\(ocr.averageConfidence, privacy: .public) route=\(String(describing: route), privacy: .public)")
        switch route {
        case .text:
            return .textOnly(text)
        case .image:
            guard let jpeg = ImageEncoder.jpegData(
                from: image, maxDimension: fallbackMaxDimension, quality: fallbackJPEGQuality
            ) else { throw OCRError.encodingFailed }
            return .imageFallback(jpeg: jpeg, ocrHint: text)
        }
    }

    /// Vision loads its text-recognition models lazily (seconds on a cold
    /// start). Running one tiny request at launch keeps the first hotkey press
    /// on the fast path.
    @concurrent
    public static func warmUp() async {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
        guard let image = context.makeImage() else { return }
        let start = ContinuousClock.now
        _ = try? await recognizeText(in: image)
        log.debug("OCR warm-up took \(String(describing: ContinuousClock.now - start), privacy: .public)")
    }

    @concurrent
    public static func recognizeText(in image: CGImage) async throws -> OCRResult {
        if #available(macOS 15.0, *) {
            return try await recognizeModern(image)
        }
        return try await recognizeLegacy(image)
    }

    // MARK: Vision (macOS 15+ Swift-native API)

    @available(macOS 15.0, *)
    @concurrent
    private static func recognizeModern(_ image: CGImage) async throws -> OCRResult {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let observations = try await request.perform(on: image)
        let lines = observations.compactMap { observation -> OCRLine? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return OCRLine(text: candidate.string,
                           confidence: Double(candidate.confidence),
                           box: observation.boundingBox.cgRect)
        }
        return assemble(lines)
    }

    // MARK: Vision (macOS 14 request-handler API)

    @concurrent
    private static func recognizeLegacy(_ image: CGImage) async throws -> OCRResult {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        let lines = (request.results ?? []).compactMap { observation -> OCRLine? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return OCRLine(text: candidate.string,
                           confidence: Double(candidate.confidence),
                           box: observation.boundingBox)
        }
        return assemble(lines)
    }

    // MARK: Reading order

    /// A recognised line; `box` is Vision-normalised (origin bottom-left).
    struct OCRLine: Sendable, Equatable {
        let text: String
        let confidence: Double
        let box: CGRect
    }

    /// Orders lines top-to-bottom (rows grouped by vertical overlap), then
    /// left-to-right within a row, and computes a char-weighted confidence.
    static func assemble(_ lines: [OCRLine]) -> OCRResult {
        let usable = lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !usable.isEmpty else { return OCRResult(text: "", averageConfidence: 0) }

        let sorted = usable.sorted { $0.box.maxY > $1.box.maxY }
        var rows: [[OCRLine]] = []
        for line in sorted {
            if let anchor = rows.last?.first,
               abs(anchor.box.midY - line.box.midY) < min(anchor.box.height, line.box.height) * 0.5 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        let text = rows
            .map { $0.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") }
            .joined(separator: "\n")

        let totalChars = usable.reduce(0) { $0 + $1.text.count }
        let weighted = usable.reduce(0.0) { $0 + $1.confidence * Double($1.text.count) }
        let average = totalChars > 0 ? weighted / Double(totalChars) : 0
        return OCRResult(text: text, averageConfidence: average)
    }
}
