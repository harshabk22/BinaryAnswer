import Foundation
import Testing
@testable import NotchAnswerCore

/// The hot key must never read the Keychain (a read can show a password
/// prompt). These tests pin the in-memory key cache behaviour.
@Suite("API key cache", .serialized)
@MainActor
struct AppSettingsKeyTests {
    private func makeSettings() -> (AppSettings, KeychainStore, UserDefaults, String) {
        let suite = "com.notchanswer.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let keychain = KeychainStore(service: suite)
        return (AppSettings(defaults: defaults, keychain: keychain), keychain, defaults, suite)
    }

    private func cleanUp(_ keychain: KeychainStore, _ defaults: UserDefaults, _ suite: String) {
        try? keychain.delete(account: ProviderKind.gemini.keychainAccount)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func providerUsesCacheNotKeychain() throws {
        let (settings, keychain, defaults, suite) = makeSettings()
        defer { cleanUp(keychain, defaults, suite) }
        settings.provider = .gemini
        try settings.setAPIKey("key-123", for: .gemini)

        // Remove the item behind the cache's back: makeProvider must still work,
        // proving it does not touch the Keychain.
        try keychain.delete(account: ProviderKind.gemini.keychainAccount)
        let provider = try #require(try settings.makeProvider() as? GeminiProvider)
        #expect(provider.apiKey == "key-123")
    }

    @Test func storedButUnloadedKeyIsNotReadOnHotKeyPath() async throws {
        let (first, keychain, defaults, suite) = makeSettings()
        defer { cleanUp(keychain, defaults, suite) }
        try first.setAPIKey("key-456", for: .gemini)

        // A fresh launch: key exists in the Keychain, cache is empty.
        let relaunched = AppSettings(defaults: defaults, keychain: keychain)
        relaunched.provider = .gemini
        #expect(relaunched.hasAPIKey(for: .gemini))
        #expect(!relaunched.isAPIKeyReady(for: .gemini))
        #expect(throws: ProviderError.missingAPIKey) { try relaunched.makeProvider() }

        await relaunched.loadAPIKeys()
        #expect(relaunched.isAPIKeyReady(for: .gemini))
        #expect((try relaunched.makeProvider() as? GeminiProvider)?.apiKey == "key-456")
    }

    @Test func removingKeyClearsCache() async throws {
        let (settings, keychain, defaults, suite) = makeSettings()
        defer { cleanUp(keychain, defaults, suite) }
        settings.provider = .gemini
        try settings.setAPIKey("key-789", for: .gemini)
        try settings.removeAPIKey(for: .gemini)
        #expect(!settings.hasAPIKey(for: .gemini))
        #expect(throws: ProviderError.missingAPIKey) { try settings.makeProvider() }
    }

    @Test func containsDoesNotNeedTheSecret() throws {
        let keychain = KeychainStore(service: "com.notchanswer.tests.\(UUID().uuidString)")
        defer { try? keychain.delete(account: "a") }
        #expect(!keychain.contains(account: "a"))
        try keychain.save("v", account: "a")
        #expect(keychain.contains(account: "a"))
    }

    @Test func lastAnswerIsMemoryOnly() {
        let (settings, keychain, defaults, suite) = makeSettings()
        defer { cleanUp(keychain, defaults, suite) }
        settings.lastAnswer = LastAnswer(text: "B", confidence: .high)
        #expect(settings.lastAnswer?.text == "B")
        let relaunched = AppSettings(defaults: defaults, keychain: keychain)
        #expect(relaunched.lastAnswer == nil)
        #expect(!defaults.dictionaryRepresentation().values.contains { "\($0)" == "B" })
    }

    /// A save made while a load is suspended must not be overwritten by the
    /// load's older result (in memory or on disk).
    @Test func saveDuringLoadWins() async throws {
        let (settings, keychain, defaults, suite) = makeSettings()
        defer { cleanUp(keychain, defaults, suite) }
        settings.provider = .gemini
        try settings.setAPIKey("old-key", for: .gemini)

        let load = Task { await settings.loadAPIKeys() }
        await Task.yield()                       // load is now reading
        try settings.setAPIKey("new-key", for: .gemini)
        await load.value

        #expect((try settings.makeProvider() as? GeminiProvider)?.apiKey == "new-key")
        #expect(keychain.read(account: ProviderKind.gemini.keychainAccount) == "new-key")
    }

    @Test func removeDuringLoadStaysRemoved() async throws {
        let (settings, keychain, defaults, suite) = makeSettings()
        defer { cleanUp(keychain, defaults, suite) }
        settings.provider = .gemini
        try settings.setAPIKey("old-key", for: .gemini)

        let load = Task { await settings.loadAPIKeys() }
        await Task.yield()
        try settings.removeAPIKey(for: .gemini)
        await load.value

        #expect(!settings.isAPIKeyReady(for: .gemini))
        #expect(keychain.read(account: ProviderKind.gemini.keychainAccount) == nil)
    }
}
