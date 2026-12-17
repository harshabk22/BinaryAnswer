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
    Keep 'answer' ultra-short: 'TRUE', 'FALSE', 'YES', 'NO', a single choice letter ('A', 'B', 'C', 'D'), \
    or at most 3 words. If the options are labelled with letters, answer with the letter only. \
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
                    "description": "TRUE, FALSE, YES, NO, a single choice letter, or at most 3 words.",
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
