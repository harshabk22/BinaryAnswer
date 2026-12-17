import Foundation
import os

/// Google Gemini `generateContent` REST provider.
///
/// Gemini 3.x notes applied here:
/// * `temperature` / `topP` / `topK` are deprecated and ignored on 3.x (and
///   slated to return HTTP 400), so they are never sent.
/// * Thinking is controlled with `thinkingConfig.thinkingLevel`; Flash-Lite
///   supports `"minimal"` (lowest latency).
/// * Structured output uses `generationConfig.responseFormat.text` (current
///   REST shape). If an endpoint rejects it, we fall back once to the legacy
///   `responseMimeType` + `responseJsonSchema` shape and remember that choice.
public struct GeminiProvider: AnswerProvider {
    public static let defaultModel = "gemini-3.5-flash-lite"
    public static let baseURL = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/")!

    public enum SchemaShape: Sendable, Equatable { case responseFormat, legacy }

    private static let preferredShape = OSAllocatedUnfairLock(initialState: SchemaShape.responseFormat)
    private static let log = Logger(subsystem: "com.notchanswer.NotchAnswer", category: "gemini")

    public let apiKey: String
    public let model: String
    let session: URLSession

    public init(apiKey: String, model: String = GeminiProvider.defaultModel) {
        self.init(apiKey: apiKey, model: model, session: ProviderHTTP.session)
    }

    init(apiKey: String, model: String, session: URLSession) {
        self.apiKey = apiKey
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
    }

    public func answer(for payload: OCRPayload) async throws -> AnswerResult {
        guard !apiKey.isEmpty else { throw ProviderError.missingAPIKey }
        let shape = Self.preferredShape.withLock { $0 }
        do {
            return try await send(payload, shape: shape)
        } catch ProviderError.http(400, let body) where shape == .responseFormat && Self.isSchemaShapeRejection(body) {
            Self.log.notice("responseFormat rejected; falling back to legacy structured-output fields")
            Self.preferredShape.withLock { $0 = .legacy }
            return try await send(payload, shape: .legacy)
        }
    }

    private func send(_ payload: OCRPayload, shape: SchemaShape) async throws -> AnswerResult {
        let url = try Self.endpoint(for: model)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try Self.makeRequestBody(payload: payload, model: model, shape: shape)

        let data = try await ProviderHTTP.send(request, session: session)
        let text = try Self.extractText(from: data)
        guard let result = AnswerResult.parse(text) else { throw ProviderError.unparseable(text) }
        return result
    }

    // MARK: Request building (unit-tested)

    static func endpoint(for model: String) throws -> URL {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._"))
        guard !model.isEmpty, model.unicodeScalars.allSatisfy(allowed.contains) else {
            throw ProviderError.invalidEndpoint
        }
        return baseURL.appending(path: "\(model):generateContent")
    }

    static func makeRequestBody(payload: OCRPayload, model: String, shape: SchemaShape) throws -> Data {
        var parts: [[String: Any]] = [["text": AnswerPrompt.userText(for: payload)]]
        if case .imageFallback(let jpeg, _) = payload {
            parts.append(["inlineData": ["mimeType": "image/jpeg", "data": jpeg.base64EncodedString()]])
        }

        var generationConfig: [String: Any] = ["maxOutputTokens": 256]
        switch shape {
        case .responseFormat:
            generationConfig["responseFormat"] = [
                "text": ["mimeType": "APPLICATION_JSON", "schema": AnswerPrompt.responseSchema],
            ]
        case .legacy:
            generationConfig["responseMimeType"] = "application/json"
            generationConfig["responseJsonSchema"] = AnswerPrompt.responseSchema
        }
        if let level = thinkingLevel(for: model) {
            generationConfig["thinkingConfig"] = ["thinkingLevel": level]
        }

        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": AnswerPrompt.system]]],
            "contents": [["role": "user", "parts": parts]],
            "generationConfig": generationConfig,
        ]
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    /// Lowest-latency thinking level per model family; `nil` = leave the default
    /// (pre-3.x models use `thinkingBudget`, and unknown aliases are left alone).
    static func thinkingLevel(for model: String) -> String? {
        let name = model.lowercased()
        guard let match = name.firstMatch(of: /^gemini-(\d+)/), let major = Int(match.1), major >= 3 else {
            return nil
        }
        if name.contains("flash-lite") { return "minimal" }
        if name.contains("flash") || name.contains("pro") { return "low" }
        return nil
    }

    static func isSchemaShapeRejection(_ body: String) -> Bool {
        body.contains("responseFormat") || body.contains("Unknown name") || body.contains("Invalid JSON payload")
    }

    // MARK: Response parsing (unit-tested)

    private struct Response: Decodable {
        struct Candidate: Decodable {
            struct Content: Decodable {
                struct Part: Decodable {
                    let text: String?
                    let thought: Bool?
                }
                let parts: [Part]?
            }
            let content: Content?
        }
        let candidates: [Candidate]?
    }

    static func extractText(from data: Data) throws -> String {
        let response = try JSONDecoder().decode(Response.self, from: data)
        let text = (response.candidates?.first?.content?.parts ?? [])
            .filter { $0.thought != true }
            .compactMap(\.text)
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ProviderError.emptyResponse }
        return text
    }
}
