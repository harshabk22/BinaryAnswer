import Foundation

/// `/v1/chat/completions` provider: local Ollama / MLX servers ($0, offline)
/// or OpenAI cloud.
public struct OpenAICompatibleProvider: AnswerProvider {
    public static let ollamaEndpoint = "http://localhost:11434/v1/chat/completions"
    public static let openAIEndpoint = "https://api.openai.com/v1/chat/completions"
    public static let defaultOllamaModel = "gemma3:4b"
    public static let defaultOpenAIModel = "gpt-5-mini"

    public let endpoint: URL
    public let apiKey: String?
    public let model: String
    let session: URLSession

    public init(endpoint: String, apiKey: String?, model: String) throws {
        try self.init(endpoint: endpoint, apiKey: apiKey, model: model, session: ProviderHTTP.session)
    }

    init(endpoint: String, apiKey: String?, model: String, session: URLSession) throws {
        guard let url = URL(string: endpoint.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host != nil else {
            throw ProviderError.invalidEndpoint
        }
        self.endpoint = url
        self.apiKey = apiKey.flatMap { $0.isEmpty ? nil : $0 }
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
        if Self.requiresAPIKey(url) && self.apiKey == nil { throw ProviderError.missingAPIKey }
    }

    public func answer(for payload: OCRPayload) async throws -> AnswerResult {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try Self.makeRequestBody(payload: payload, model: model, endpoint: endpoint)

        let data = try await ProviderHTTP.send(request, session: session)
        let text = try Self.extractText(from: data)
        guard let result = AnswerResult.parse(text) else { throw ProviderError.unparseable(text) }
        return result
    }

    // MARK: Request building (unit-tested)

    static func isLocal(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".local")
    }

    static func isOpenAICloud(_ url: URL) -> Bool {
        url.host?.lowercased() == "api.openai.com"
    }

    static func requiresAPIKey(_ url: URL) -> Bool { isOpenAICloud(url) }

    static func makeRequestBody(payload: OCRPayload, model: String, endpoint: URL) throws -> Data {
        let userContent: Any
        switch payload {
        case .textOnly:
            userContent = AnswerPrompt.userText(for: payload)
        case .imageFallback(let jpeg, _):
            userContent = [
                ["type": "text", "text": AnswerPrompt.userText(for: payload)],
                ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(jpeg.base64EncodedString())"]],
            ]
        }

        var body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": AnswerPrompt.system],
                ["role": "user", "content": userContent],
            ],
            "response_format": ["type": "json_object"],
            "stream": false,
        ]
        if isOpenAICloud(endpoint) {
            // Current OpenAI models reject `max_tokens` and fixed `temperature`;
            // reasoning models also spend completion tokens before answering.
            body["max_completion_tokens"] = 1_024
        } else {
            // Local servers (Ollama / MLX / LM Studio): tiny output, deterministic.
            body["max_tokens"] = 64
            body["temperature"] = 0
        }
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    // MARK: Response parsing (unit-tested)

    private struct Response: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String? }
            let message: Message?
        }
        let choices: [Choice]?
    }

    static func extractText(from data: Data) throws -> String {
        let response = try JSONDecoder().decode(Response.self, from: data)
        let text = response.choices?.first?.message?.content?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { throw ProviderError.emptyResponse }
        return text
    }
}
