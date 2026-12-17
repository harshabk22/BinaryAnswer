import Foundation

/// A pluggable backend that turns an OCR payload into a compact answer.
public protocol AnswerProvider: Sendable {
    func answer(for payload: OCRPayload) async throws -> AnswerResult
}

public enum ProviderError: Error, Sendable, Equatable {
    case missingAPIKey
    case invalidEndpoint
    case http(status: Int, body: String)
    case emptyResponse
    case unparseable(String)
}

/// Shared prompt and transport pieces.
public enum AnswerPrompt {
    public static let system = """
    You extract the single best final answer to the question shown. \
    Reply ONLY as JSON matching {"answer": string, "confidence": "high"|"medium"|"low"}. \
    The answer must be a short label, never the option's text: \
    True/False questions -> 'TRUE' or 'FALSE'. Yes/No questions -> 'YES' or 'NO'. \
    Multiple choice -> the option's letter only ('A', 'B', 'C', 'D', ...). If the options have no \
    letters, letter them yourself by position: the first option is 'A', the second 'B', and so on, \
    reading top to bottom, then left to right. If the options are numbered, answer with the number. \
    If more than one option is correct, join the letters with commas, e.g. 'A,C'. \
    Only when there are no options at all, answer in at most 3 words. \
    No explanation.
    """

    public static func userText(for payload: OCRPayload) -> String {
        switch payload {
        case .textOnly(let text):
            return "Screen text (OCR):\n\(text)"
        case .imageFallback(_, let hint):
            let trimmed = hint.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty
                ? "Answer the question in the attached screenshot."
                : "Answer the question in the attached screenshot. Partial OCR hint:\n\(trimmed)"
        }
    }

    /// JSON Schema for `{answer, confidence}` (key order = output order).
    public static var responseSchema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "answer": [
                    "type": "string",
                    "description": "TRUE, FALSE, YES, NO, an option letter by position (A = first option), letters joined by commas, an option number, or at most 3 words when there are no options. Never the option text.",
                ],
                "confidence": [
                    "type": "string",
                    "enum": ["high", "medium", "low"],
                ],
            ],
            "required": ["answer", "confidence"],
        ]
    }
}

/// Ephemeral session: no URL cache, cookies or credentials persisted to disk.
enum ProviderHTTP {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    /// Transient server-side statuses (e.g. Gemini's 503 "high demand") get
    /// retried; client errors and 429 rate limits are reported at once.
    static let retryableStatuses: Set<Int> = [500, 502, 503, 504]
    static let retryDelays: [Duration] = [.milliseconds(350), .milliseconds(900)]

    static func send(_ request: URLRequest, session: URLSession,
                     retryDelays: [Duration] = ProviderHTTP.retryDelays) async throws -> Data {
        var attempt = 0
        while true {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw ProviderError.emptyResponse }
            if (200..<300).contains(http.statusCode) { return data }
            if retryableStatuses.contains(http.statusCode), attempt < retryDelays.count {
                try await Task.sleep(for: retryDelays[attempt]) // throws on cancellation
                attempt += 1
                continue
            }
            let body = String(decoding: data.prefix(600), as: UTF8.self)
            throw ProviderError.http(status: http.statusCode, body: body)
        }
    }
}
