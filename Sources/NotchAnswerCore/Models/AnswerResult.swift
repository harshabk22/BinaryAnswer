import Foundation

/// Model-reported confidence. Unknown or missing values decode as `.low`.
public enum AnswerConfidence: String, Codable, Sendable, CaseIterable {
    case high, medium, low

    public init(lenient raw: String?) {
        let cleaned = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        self = AnswerConfidence(rawValue: cleaned) ?? .low
    }
}

/// The decoded `{ "answer": string, "confidence": "high"|"medium"|"low" }` response.
public struct AnswerResult: Sendable, Equatable {
    public static let maxWords = 3
    public static let maxCharacters = 32

    public let answer: String
    public let confidence: AnswerConfidence

    public init(answer: String, confidence: AnswerConfidence) {
        self.answer = AnswerResult.normalize(answer)
        self.confidence = confidence
    }

    // MARK: Parsing

    /// Parses a raw model reply. Tolerates code fences, surrounding prose,
    /// extra whitespace, odd value types and a bare short answer. Returns `nil`
    /// when nothing usable is present.
    public static func parse(_ raw: String) -> AnswerResult? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Strict JSON object (possibly wrapped in fences / prose).
        if let object = extractJSONObject(from: trimmed),
           let data = object.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(AnswerResult.self, from: data),
           !decoded.answer.isEmpty {
            return decoded
        }

        // 2. Truncated / malformed JSON that still carries an answer field.
        if let match = trimmed.firstMatch(of: /"answer"\s*:\s*"([^"\n]{1,80})"/) {
            let confidence = trimmed.firstMatch(of: /"confidence"\s*:\s*"([A-Za-z]+)"/)
                .map { String($0.1) }
            let result = AnswerResult(answer: String(match.1), confidence: AnswerConfidence(lenient: confidence))
            return result.answer.isEmpty ? nil : result
        }

        // 3. A bare short answer such as `TRUE` or `B`.
        if !trimmed.contains("{"), !trimmed.contains("}") {
            let words = trimmed.split(whereSeparator: \.isWhitespace)
            if words.count <= maxWords, trimmed.count <= maxCharacters {
                let result = AnswerResult(answer: trimmed, confidence: .low)
                return result.answer.isEmpty ? nil : result
            }
        }
        return nil
    }

    static func extractJSONObject(from text: String) -> String? {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"),
              start < end else { return nil }
        return String(text[start...end])
    }

    // MARK: Normalisation

    private static let upperTokens: Set<String> = ["true", "false", "yes", "no"]

    /// Produces the compact badge text: trims quotes/punctuation, strips an
    /// `Answer:` prefix, unwraps `(B)` / `B)` / `B.`, upper-cases booleans and
    /// choice letters, and caps the length.
    static func normalize(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`*“”‘’"))

        if let prefix = text.firstMatch(of: /^(?i)(final\s+)?(answer|option|choice)\s*[:\-]?\s*/) {
            text = String(text[prefix.range.upperBound...])
        }

        // Collapse internal whitespace.
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")

        // Choice letter forms: "(b)", "b)", "b.", "b:" -> "B"
        if let letter = text.wholeMatch(of: /^\(?([A-Ha-h])[\)\.:]?$/) {
            return String(letter.1).uppercased()
        }
        // "B) Paris" / "(C) 42" / "B. Paris" / "B: Paris" -> keep the letter only
        // (the pill shows the choice, never the option's long text).
        if let letter = text.firstMatch(of: /^\(?([A-Ha-h])[\)\.:]\s+\S/) {
            return String(letter.1).uppercased()
        }
        // Several correct options: "A, C" / "a and c" / "A & C" -> "A,C".
        if let multi = text.wholeMatch(of: /^(?i)\(?[A-H]\)?((\s*(,|&|and)\s*)\(?[A-H]\)?)+$/) {
            let letters = String(multi.0).uppercased()
                .replacing(/AND|&|,|\(|\)/, with: " ")
                .split(whereSeparator: \.isWhitespace)
            return letters.joined(separator: ",")
        }
        // Numbered options: "(2)" / "2)" / "2." -> "2".
        if let number = text.wholeMatch(of: /^\(?(\d{1,2})[\)\.]?$/) {
            return String(number.1)
        }

        // Trailing sentence punctuation.
        while let last = text.last, ".!,;:".contains(last) {
            text.removeLast()
        }

        if upperTokens.contains(text.lowercased()) {
            return text.uppercased()
        }

        let words = text.split(separator: " ")
        if words.count > maxWords {
            text = words.prefix(maxWords).joined(separator: " ")
        }
        if text.count > maxCharacters {
            text = String(text.prefix(maxCharacters))
        }
        return text
    }
}

extension AnswerResult: Decodable {
    private enum CodingKeys: String, CodingKey { case answer, confidence }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let answer: String
        if let string = try? container.decode(String.self, forKey: .answer) {
            answer = string
        } else if let bool = try? container.decode(Bool.self, forKey: .answer) {
            answer = bool ? "TRUE" : "FALSE"
        } else if let int = try? container.decode(Int.self, forKey: .answer) {
            answer = String(int)
        } else if let double = try? container.decode(Double.self, forKey: .answer) {
            answer = String(double)
        } else {
            throw DecodingError.dataCorruptedError(
                forKey: .answer, in: container, debugDescription: "answer is not a scalar")
        }
        let confidence = try? container.decodeIfPresent(String.self, forKey: .confidence)
        self.init(answer: answer, confidence: AnswerConfidence(lenient: confidence ?? nil))
    }
}
