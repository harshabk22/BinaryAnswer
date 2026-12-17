import Foundation
import Testing
@testable import NotchAnswerCore

/// Serves a scripted sequence of status codes, one per request.
final class ScriptedProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var statuses: [Int] = []
    nonisolated(unsafe) static var requestCount = 0
    static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let status: Int = Self.lock.withLock {
            Self.requestCount += 1
            return Self.statuses.isEmpty ? 200 : Self.statuses.removeFirst()
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"status":\#(status)}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("HTTP retry", .serialized)
struct RetryTests {
    private func session(_ statuses: [Int]) -> URLSession {
        ScriptedProtocol.lock.withLock {
            ScriptedProtocol.statuses = statuses
            ScriptedProtocol.requestCount = 0
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScriptedProtocol.self]
        return URLSession(configuration: configuration)
    }

    private let request = URLRequest(url: URL(string: "https://example.invalid/x")!)
    private let fast: [Duration] = [.milliseconds(1), .milliseconds(1)]

    @Test func retriesTransient503ThenSucceeds() async throws {
        let data = try await ProviderHTTP.send(request, session: session([503, 200]), retryDelays: fast)
        #expect(String(decoding: data, as: UTF8.self).contains("200"))
        #expect(ScriptedProtocol.requestCount == 2)
    }

    @Test func givesUpAfterTwoRetries() async throws {
        await #expect(throws: ProviderError.self) {
            try await ProviderHTTP.send(request, session: session([503, 502, 500, 200]), retryDelays: fast)
        }
        #expect(ScriptedProtocol.requestCount == 3)
    }

    @Test func doesNotRetryClientErrorsOrRateLimits() async throws {
        for status in [400, 401, 429] {
            await #expect(throws: ProviderError.self) {
                try await ProviderHTTP.send(request, session: session([status, 200]), retryDelays: fast)
            }
            #expect(ScriptedProtocol.requestCount == 1)
        }
    }
}
