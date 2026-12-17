import Foundation
import Observation

public enum ProviderKind: String, CaseIterable, Identifiable, Sendable {
    case gemini
    case ollama
    case openAI

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .gemini: "Gemini"
        case .ollama: "Local (Ollama / MLX)"
        case .openAI: "OpenAI"
        }
    }

    /// Keychain account name for this provider's key.
    public var keychainAccount: String { "apiKey.\(rawValue)" }

    public var usesAPIKey: Bool { self != .ollama }
    public var hasEditableEndpoint: Bool { self != .gemini }

    /// Where a new user creates a key.
    public var apiKeyPage: URL? {
        switch self {
        case .gemini: URL(string: "https://aistudio.google.com/apikey")
        case .openAI: URL(string: "https://platform.openai.com/api-keys")
        case .ollama: nil
        }
    }
}

/// An answer kept in memory for the Settings "Last answer" line.
public struct LastAnswer: Sendable, Equatable {
    public let text: String
    public let confidence: AnswerConfidence
    public let date: Date

    public init(text: String, confidence: AnswerConfidence, date: Date = .now) {
        self.text = text
        self.confidence = confidence
        self.date = date
    }
}

/// User preferences (UserDefaults) + API keys (Keychain).
@MainActor
@Observable
public final class AppSettings {
    private enum Key {
        static let isActive = "isActive"
        static let provider = "provider"
        static let geminiModel = "geminiModel"
        static let ollamaModel = "ollamaModel"
        static let ollamaEndpoint = "ollamaEndpoint"
        static let openAIModel = "openAIModel"
        static let openAIEndpoint = "openAIEndpoint"
        static let autoHideSeconds = "autoHideSeconds"
        static let hotKey = "hotKey"
    }

    public static let autoHideChoices: [Double] = [2, 3, 4, 6, 8]

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored public let keychain: KeychainStore

    public var isActive: Bool { didSet { defaults.set(isActive, forKey: Key.isActive) } }
    public var provider: ProviderKind { didSet { defaults.set(provider.rawValue, forKey: Key.provider) } }
    public var geminiModel: String { didSet { defaults.set(geminiModel, forKey: Key.geminiModel) } }
    public var ollamaModel: String { didSet { defaults.set(ollamaModel, forKey: Key.ollamaModel) } }
    public var ollamaEndpoint: String { didSet { defaults.set(ollamaEndpoint, forKey: Key.ollamaEndpoint) } }
    public var openAIModel: String { didSet { defaults.set(openAIModel, forKey: Key.openAIModel) } }
    public var openAIEndpoint: String { didSet { defaults.set(openAIEndpoint, forKey: Key.openAIEndpoint) } }
    public var autoHideSeconds: Double { didSet { defaults.set(autoHideSeconds, forKey: Key.autoHideSeconds) } }
    public var hotKey: HotKeyPreset { didSet { defaults.set(hotKey.rawValue, forKey: Key.hotKey) } }

    /// Bumped whenever a key is saved/removed so views refresh their status.
    public private(set) var keyRevision = 0

    /// The most recent answer, shown in Settings so a missed pill doesn't
    /// need another (paid) request. Memory only: never written to disk.
    public var lastAnswer: LastAnswer?

    public init(defaults: UserDefaults = .standard,
                keychain: KeychainStore = KeychainStore(service: "com.notchanswer.NotchAnswer")) {
        self.defaults = defaults
        self.keychain = keychain
        isActive = defaults.object(forKey: Key.isActive) as? Bool ?? true
        provider = defaults.string(forKey: Key.provider).flatMap(ProviderKind.init(rawValue:)) ?? .gemini
        geminiModel = Self.nonEmpty(defaults.string(forKey: Key.geminiModel)) ?? GeminiProvider.defaultModel
        ollamaModel = Self.nonEmpty(defaults.string(forKey: Key.ollamaModel)) ?? OpenAICompatibleProvider.defaultOllamaModel
        ollamaEndpoint = Self.nonEmpty(defaults.string(forKey: Key.ollamaEndpoint)) ?? OpenAICompatibleProvider.ollamaEndpoint
        openAIModel = Self.nonEmpty(defaults.string(forKey: Key.openAIModel)) ?? OpenAICompatibleProvider.defaultOpenAIModel
        openAIEndpoint = Self.nonEmpty(defaults.string(forKey: Key.openAIEndpoint)) ?? OpenAICompatibleProvider.openAIEndpoint
        let storedHide = defaults.double(forKey: Key.autoHideSeconds)
        autoHideSeconds = storedHide > 0 ? storedHide : 4
        hotKey = defaults.string(forKey: Key.hotKey).flatMap(HotKeyPreset.init(rawValue:)) ?? .optionShiftS
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }

    // MARK: Model / endpoint for the selected provider

    public var currentModel: String {
        get {
            switch provider {
            case .gemini: geminiModel
            case .ollama: ollamaModel
            case .openAI: openAIModel
            }
        }
        set {
            switch provider {
            case .gemini: geminiModel = newValue
            case .ollama: ollamaModel = newValue
            case .openAI: openAIModel = newValue
            }
        }
    }

    public var currentEndpoint: String {
        get { provider == .openAI ? openAIEndpoint : ollamaEndpoint }
        set {
            switch provider {
            case .gemini: break
            case .ollama: ollamaEndpoint = newValue
            case .openAI: openAIEndpoint = newValue
            }
        }
    }

    // MARK: API keys (Keychain at rest, memory while running)
    //
    // The hot-key path must never touch the Keychain: decrypting an item can
    // show a password prompt, which blocks the main thread and steals focus
    // from the user's app. Keys are read once, off the main thread, by
    // `loadAPIKeys()` (at launch and when Settings opens) and kept in memory.

    @ObservationIgnored private var keyCache: [ProviderKind: String] = [:]
    @ObservationIgnored private var isLoadingKeys = false
    /// Per-provider count of user saves/removes, so an in-flight load can tell
    /// which providers changed while it was reading.
    @ObservationIgnored private var keyWrites: [ProviderKind: Int] = [:]

    /// Reads every stored key into memory. May show a one-time Keychain prompt
    /// (e.g. after the app's signature changed); never call it from the hot key.
    public func loadAPIKeys() async {
        guard !isLoadingKeys else { return }
        isLoadingKeys = true
        defer { isLoadingKeys = false }
        // Settings stays usable while the read is suspended (it can wait on a
        // Keychain prompt), so a key saved or removed meanwhile must win over
        // what this read returns.
        let writesBefore = keyWrites
        let loaded = await Self.readKeys(from: keychain)
        let unchanged = ProviderKind.allCases.filter {
            $0.usesAPIKey && keyWrites[$0, default: 0] == writesBefore[$0, default: 0]
        }
        for kind in unchanged {
            keyCache[kind] = loaded[kind]
        }
        keyRevision += 1

        // One-time re-creation under the current signature. Runs on the main
        // actor with no suspension, so no Save/Remove can interleave, and only
        // for providers the user didn't change during the read.
        if defaults.integer(forKey: Self.keychainGenerationKey) < Self.keychainItemGeneration {
            var allOK = true
            for kind in unchanged {
                guard let value = loaded[kind] else { continue }
                do { try keychain.save(value, account: kind.keychainAccount) }
                catch { allOK = false }
            }
            if allOK { defaults.set(Self.keychainItemGeneration, forKey: Self.keychainGenerationKey) }
        }
    }

    /// Bump when the signing identity changes, so items are re-created once
    /// under the new signature.
    nonisolated static let keychainItemGeneration = 2
    nonisolated static let keychainGenerationKey = "keychainItemGeneration"

    @concurrent
    nonisolated private static func readKeys(from keychain: KeychainStore) async -> [ProviderKind: String] {
        var keys: [ProviderKind: String] = [:]
        for kind in ProviderKind.allCases where kind.usesAPIKey {
            // Attribute-only existence check first: never prompts.
            guard keychain.contains(account: kind.keychainAccount) else { continue }
            if let value = keychain.read(account: kind.keychainAccount) {
                keys[kind] = value
            }
        }
        return keys
    }

    /// Whether a key is stored. Never decrypts the secret, so it never prompts.
    public func hasAPIKey(for provider: ProviderKind) -> Bool {
        _ = keyRevision
        return keyCache[provider] != nil || keychain.contains(account: provider.keychainAccount)
    }

    /// Whether the stored key is loaded in memory and ready for the hot key.
    public func isAPIKeyReady(for provider: ProviderKind) -> Bool {
        _ = keyRevision
        return keyCache[provider] != nil
    }

    public func setAPIKey(_ key: String, for provider: ProviderKind) throws {
        try keychain.save(key, account: provider.keychainAccount)
        keyWrites[provider, default: 0] += 1
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        keyCache[provider] = trimmed.isEmpty ? nil : trimmed
        keyRevision += 1
    }

    public func removeAPIKey(for provider: ProviderKind) throws {
        try keychain.delete(account: provider.keychainAccount)
        keyWrites[provider, default: 0] += 1
        keyCache[provider] = nil
        keyRevision += 1
    }

    // MARK: Provider factory

    /// Builds the provider from in-memory state only (no Keychain access), so
    /// it is safe to call on every hot-key press.
    public func makeProvider() throws -> any AnswerProvider {
        switch provider {
        case .gemini:
            guard let key = keyCache[.gemini] else { throw ProviderError.missingAPIKey }
            return GeminiProvider(apiKey: key, model: geminiModel)
        case .ollama:
            return try OpenAICompatibleProvider(endpoint: ollamaEndpoint, apiKey: nil, model: ollamaModel)
        case .openAI:
            return try OpenAICompatibleProvider(
                endpoint: openAIEndpoint,
                apiKey: keyCache[.openAI],
                model: openAIModel
            )
        }
    }
}
