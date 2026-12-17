import Foundation
import Testing
@testable import NotchAnswerCore

@Suite("Providers")
struct ProviderTests {
    private func json(_ data: Data) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: Gemini

    @Test func geminiTextRequestUsesStructuredOutputAndNoSamplingParams() throws {
        let data = try GeminiProvider.makeRequestBody(payload: .textOnly("Is 2+2=4?"), model: "gemini-3.5-flash-lite", shape: .responseFormat)
        let body = try json(data)
        let config = try #require(body["generationConfig"] as? [String: Any])
        for deprecated in ["temperature", "topP", "topK", "candidateCount"] {
            #expect(config[deprecated] == nil, "must not send \(deprecated)")
        }
        let format = try #require((config["responseFormat"] as? [String: Any])?["text"] as? [String: Any])
        #expect(format["mimeType"] as? String == "APPLICATION_JSON")
        let schema = try #require(format["schema"] as? [String: Any])
        #expect((schema["required"] as? [String]) == ["answer", "confidence"])
        #expect((config["thinkingConfig"] as? [String: Any])?["thinkingLevel"] as? String == "minimal")

        let system = try #require(((body["systemInstruction"] as? [String: Any])?["parts"] as? [[String: Any]])?.first?["text"] as? String)
        #expect(system == AnswerPrompt.system)

        let parts = try #require(((body["contents"] as? [[String: Any]])?.first?["parts"]) as? [[String: Any]])
        #expect(parts.count == 1)
        #expect((parts[0]["text"] as? String)?.contains("Is 2+2=4?") == true)
    }

    @Test func geminiImageRequestCarriesInlineJPEG() throws {
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02])
        let data = try GeminiProvider.makeRequestBody(payload: .imageFallback(jpeg: jpeg, ocrHint: "hint"), model: "gemini-3.5-flash-lite", shape: .responseFormat)
        let parts = try #require(((try json(data)["contents"] as? [[String: Any]])?.first?["parts"]) as? [[String: Any]])
        let inline = try #require(parts.last?["inlineData"] as? [String: Any])
        #expect(inline["mimeType"] as? String == "image/jpeg")
        #expect(inline["data"] as? String == jpeg.base64EncodedString())
    }

    @Test func geminiLegacyShapeUsesResponseJsonSchema() throws {
        let config = try #require(try json(GeminiProvider.makeRequestBody(payload: .textOnly("q"), model: "gemini-3.5-flash-lite", shape: .legacy))["generationConfig"] as? [String: Any])
        #expect(config["responseFormat"] == nil)
        #expect(config["responseMimeType"] as? String == "application/json")
        #expect(config["responseJsonSchema"] != nil)
    }

    @Test func geminiThinkingLevelPerModel() {
        #expect(GeminiProvider.thinkingLevel(for: "gemini-3.5-flash-lite") == "minimal")
        #expect(GeminiProvider.thinkingLevel(for: "gemini-3.8-flash") == "low")
        #expect(GeminiProvider.thinkingLevel(for: "gemini-2.5-flash") == nil)
        #expect(GeminiProvider.thinkingLevel(for: "gemini-flash-latest") == nil)
    }

    @Test func geminiEndpointRejectsInjection() throws {
        #expect(try GeminiProvider.endpoint(for: "gemini-3.5-flash-lite").absoluteString
                == "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent")
        #expect(throws: ProviderError.invalidEndpoint) { try GeminiProvider.endpoint(for: "../evil?x=1") }
        #expect(throws: ProviderError.invalidEndpoint) { try GeminiProvider.endpoint(for: "") }
    }

    @Test func geminiResponseSkipsThoughtParts() throws {
        let raw = #"{"candidates":[{"content":{"parts":[{"text":"thinking...","thought":true},{"text":"{\"answer\":\"A\",\"confidence\":\"high\"}"}]}}]}"#
        let text = try GeminiProvider.extractText(from: Data(raw.utf8))
        #expect(AnswerResult.parse(text) == AnswerResult(answer: "A", confidence: .high))
        #expect(throws: ProviderError.emptyResponse) { try GeminiProvider.extractText(from: Data(#"{"candidates":[]}"#.utf8)) }
    }

    @Test func geminiSchemaRejectionDetection() {
        #expect(GeminiProvider.isSchemaShapeRejection(#"Invalid JSON payload received. Unknown name "responseFormat""#))
        #expect(!GeminiProvider.isSchemaShapeRejection(#"API key not valid"#))
    }

    // MARK: OpenAI-compatible

    @Test func ollamaRequestIsSmallAndDeterministic() throws {
        let url = URL(string: OpenAICompatibleProvider.ollamaEndpoint)!
        let body = try json(OpenAICompatibleProvider.makeRequestBody(payload: .textOnly("q"), model: "gemma3:4b", endpoint: url))
        #expect(body["max_tokens"] as? Int == 64)
        #expect(body["max_completion_tokens"] == nil)
        #expect((body["response_format"] as? [String: Any])?["type"] as? String == "json_object")
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.first?["role"] as? String == "system")
        #expect(messages.last?["content"] is String)
    }

    @Test func openAICloudUsesMaxCompletionTokensAndDataURLImage() throws {
        let url = URL(string: OpenAICompatibleProvider.openAIEndpoint)!
        let jpeg = Data([0xFF, 0xD8, 0x00])
        let body = try json(OpenAICompatibleProvider.makeRequestBody(payload: .imageFallback(jpeg: jpeg, ocrHint: ""), model: "gpt-5-mini", endpoint: url))
        #expect(body["max_tokens"] == nil)
        #expect(body["temperature"] == nil)
        #expect(body["max_completion_tokens"] as? Int == 1_024)
        let content = try #require((body["messages"] as? [[String: Any]])?.last?["content"] as? [[String: Any]])
        let imageURL = try #require((content.last?["image_url"] as? [String: Any])?["url"] as? String)
        #expect(imageURL == "data:image/jpeg;base64,\(jpeg.base64EncodedString())")
    }

    @Test func openAICloudRequiresKeyButLocalDoesNot() throws {
        #expect(throws: ProviderError.missingAPIKey) {
            try OpenAICompatibleProvider(endpoint: OpenAICompatibleProvider.openAIEndpoint, apiKey: "", model: "m")
        }
        _ = try OpenAICompatibleProvider(endpoint: OpenAICompatibleProvider.ollamaEndpoint, apiKey: nil, model: "m")
        #expect(throws: ProviderError.invalidEndpoint) {
            try OpenAICompatibleProvider(endpoint: "file:///etc/passwd", apiKey: nil, model: "m")
        }
    }

    @Test func openAIResponseParsing() throws {
        let raw = #"{"choices":[{"message":{"role":"assistant","content":" {\"answer\":\"yes\",\"confidence\":\"medium\"} "}}]}"#
        let text = try OpenAICompatibleProvider.extractText(from: Data(raw.utf8))
        #expect(AnswerResult.parse(text) == AnswerResult(answer: "YES", confidence: .medium))
        #expect(throws: ProviderError.emptyResponse) {
            try OpenAICompatibleProvider.extractText(from: Data(#"{"choices":[{"message":{"content":null}}]}"#.utf8))
        }
    }

    @Test func keychainRoundTrip() throws {
        let store = KeychainStore(service: "com.notchanswer.tests.\(UUID().uuidString)")
        let account = "apiKey.test"
        defer { try? store.delete(account: account) }
        #expect(store.read(account: account) == nil)
        try store.save("  secret-1  ", account: account)
        #expect(store.read(account: account) == "secret-1")
        try store.save("secret-2", account: account)
        #expect(store.read(account: account) == "secret-2")
        try store.save("", account: account)
        #expect(store.read(account: account) == nil)
    }
}
