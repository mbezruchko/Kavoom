import Foundation
import Security

/// Settings › AI Features › Chat about pages: ⌘E opens a chat beside the page, on the side away from the sidebar,
/// with an AI the person connects with their own key: Anthropic's, or any server that speaks OpenAI's Chat
/// Completions (OpenAI, OpenRouter, Groq, Mistral, Ollama and LM Studio on this Mac). Each tab has its own
/// conversation (`AIChatStore`), kept in memory only. Nothing is sent until a message is.
@MainActor
enum AIChat {
    static var defaults: UserDefaults = .standard
    /// Where the keys are kept: the Keychain, or memory in tests.
    static var keys: any AIChatKeyStore = AIChatKeychain()

    enum Provider: String, CaseIterable, Sendable {
        case anthropic
        case openAICompatible = "openai"
    }

    private static let onKey = "AIChat"
    private static let providerKey = "AIChatProvider"
    private static let serverKey = "AIChatServer"
    private static func modelKey(_ provider: Provider) -> String { "AIChatModel.\(provider.rawValue)" }
    private static func translationModelKey(_ provider: Provider) -> String { "AITranslationModel.\(provider.rawValue)" }

    static let defaultServer = "https://api.openai.com/v1"
    /// The model a new Anthropic connection starts with.
    static let defaultAnthropicModel = "claude-opus-5-5"

    /// The setting, or the provider, its server, key or model changed.
    static let changed = Signal<Void>()

    /// Off until turned on in Settings › AI Features.
    static var isOn: Bool {
        get { defaults.object(forKey: onKey) as? Bool ?? false }
        set {
            defaults.set(newValue, forKey: onKey)
            // Turned off, every chat goes, the ones on their way stopped.
            if !newValue { AIChatStore.removeAll() }
            changed.send()
        }
    }

    static var provider: Provider {
        get { defaults.string(forKey: providerKey).flatMap(Provider.init(rawValue:)) ?? .anthropic }
        set {
            defaults.set(newValue.rawValue, forKey: providerKey)
            changed.send()
        }
    }

    /// The OpenAI-compatible server's address, up to the version (`…/v1`).
    static var serverAddress: String {
        get {
            let saved = defaults.string(forKey: serverKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return saved.isEmpty ? defaultServer : saved
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == defaultServer { defaults.removeObject(forKey: serverKey) } else { defaults.set(trimmed, forKey: serverKey) }
            changed.send()
        }
    }

    /// The default model, Settings' choice: each new chat starts with it. Each provider keeps its own, so going back
    /// to one finds it as it was.
    static func model(for provider: Provider) -> String {
        let saved = defaults.string(forKey: modelKey(provider))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !saved.isEmpty { return saved }
        return provider == .anthropic ? defaultAnthropicModel : ""
    }

    static func setModel(_ model: String, for provider: Provider) {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { defaults.removeObject(forKey: modelKey(provider)) } else { defaults.set(trimmed, forKey: modelKey(provider)) }
        changed.send()
    }

    static var model: String { model(for: provider) }

    /// The model translating, when Settings › Translation › Translate with is set to the AI: the one chosen there,
    /// or the chat's default until one is. Each provider keeps its own.
    static func translationModel(for provider: Provider) -> String {
        let saved = defaults.string(forKey: translationModelKey(provider))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return saved.isEmpty ? model(for: provider) : saved
    }

    static func setTranslationModel(_ model: String, for provider: Provider) {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { defaults.removeObject(forKey: translationModelKey(provider)) } else { defaults.set(trimmed, forKey: translationModelKey(provider)) }
        changed.send()
    }

    static var translationModel: String { translationModel(for: provider) }

    /// The key for the provider chosen now, if one was given. An OpenAI-compatible service's key goes only to the
    /// server it was given for: pointed at another (a server on your network, or wherever a changed setting points),
    /// Kavoom sends none until you give one there, so a key for one service never reaches another.
    static var key: SecretString? {
        guard let key = keys.key(for: provider) else { return nil }
        guard provider == .openAICompatible else { return key }
        let here = keyServer(serverAddress)
        guard let given = keys.server(for: provider) else {
            // A key kept from before keys knew their server: it was given for the one set now.
            if let here { keys.setServer(here, for: provider) }
            return key
        }
        return given == here ? key : nil
    }

    /// The origin of an OpenAI-compatible server's address, which its key is kept with.
    nonisolated static func keyServer(_ address: String) -> String? {
        OpenAICompatibleClient.base(address).flatMap { URL(string: $0) }.flatMap { SiteOrigin.of($0) }
    }

    static func setKey(_ key: String, for provider: Provider) {
        keys.setKey(key, for: provider)
        if provider == .openAICompatible {
            keys.setServer(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : keyServer(serverAddress), for: provider)
        }
        // Another key may see other models.
        listed = listed.filter { !$0.key.hasPrefix(provider.rawValue + "|") }
        changed.send()
    }

    // MARK: What the AI may do

    private static func flag(_ key: String) -> Bool { defaults.object(forKey: key) as? Bool ?? true }
    private static func setFlag(_ key: String, _ on: Bool) {
        defaults.set(on, forKey: key)
        changed.send()
    }

    /// The page's pictures go with a question, for the model to look at.
    static var seesPictures: Bool {
        get { flag("AIChatSeesPictures") }
        set { setFlag("AIChatSeesPictures", newValue) }
    }

    /// The model may look for pictures (`find_pictures`, on Wikimedia Commons), shown above its reply.
    static var findsPictures: Bool {
        get { flag("AIChatFindsPictures") }
        set { setFlag("AIChatFindsPictures", newValue) }
    }

    /// Claude may search the web and read pages, on Anthropic's side. Anthropic only.
    static var searchesWeb: Bool {
        get { flag("AIChatSearchesWeb") }
        set { setFlag("AIChatSearchesWeb", newValue) }
    }

    /// The chat floats over the page, tucked away at the window's far edge until the pointer comes for it, instead of
    /// docking beside the page. The same in every window.
    static var floats: Bool {
        get { defaults.object(forKey: "AIChatFloats") as? Bool ?? false }
        set {
            defaults.set(newValue, forKey: "AIChatFloats")
            changed.send()
        }
    }

    /// What a new chat may use, as set now: a chat keeps what it started with, so its history stays as it was sent.
    static var tools: AITools {
        AITools(findPictures: findsPictures, webSearch: searchesWeb && provider == .anthropic)
    }

    /// Models that turned down pictures or tools (a small model on this Mac, say): asked plainly from then on, while
    /// Kavoom runs.
    private static var plainModels: Set<String> = []
    private static func plainKey(_ model: String) -> String { provider.rawValue + "|" + serverAddress + "|" + model }
    static func isPlain(_ model: String) -> Bool { plainModels.contains(plainKey(model)) }
    static func markPlain(_ model: String) { plainModels.insert(plainKey(model)) }

    // MARK: Models

    /// The service's models as last listed, by connection (the provider, and the server for OpenAI-compatible).
    private static var listed: [String: [String]] = [:]
    private static var listKey: String { provider.rawValue + "|" + (provider == .openAICompatible ? serverAddress : "") }

    /// The models listed for the connection as it is now; empty until they've been asked for.
    static var knownModels: [String] { listed[listKey] ?? [] }

    /// The service answered with its models: menus that show them (Settings › Translation) show them as listed.
    static let modelsListed = Signal<Void>()

    /// Asks the service for its models (Settings, and the chat's model menu), and keeps the list.
    @discardableResult
    static func listModels() async throws -> [String] {
        let key = listKey
        let models = try await AIClient.models(connection.client)
        listed[key] = models
        modelsListed.send()
        return models
    }

    /// Whether a chat message could be sent: the chat is on, and the AI is connected.
    static var isReady: Bool { isReady(model: model) }

    /// The same, for a chat that talks to `model`.
    static func isReady(model: String) -> Bool { isOn && isConnected(model: model) }

    /// Whether the AI service is connected, with the chat on or not (translation uses it too): a model, and a key
    /// where the provider needs one (a server on this Mac, like Ollama's, takes none).
    static var isConnected: Bool { isConnected(model: model) }

    static func isConnected(model: String) -> Bool {
        guard !model.isEmpty else { return false }
        switch provider {
        case .anthropic: return key?.isEmpty == false
        case .openAICompatible: return URL(string: serverAddress)?.scheme != nil
        }
    }

    /// The connection as set now, to the default model.
    static var connection: AIConnection { connection(model: model) }

    /// The connection as set now, to `model` (a chat's own choice).
    static func connection(model: String) -> AIConnection {
        AIConnection(provider: provider, server: serverAddress, key: key, model: model, countsUsage: AISpend.customPrice != nil)
    }
}

/// What a request needs from the settings, read on the main actor and handed to the request off it.
nonisolated struct AIConnection: Sendable {
    let provider: AIChat.Provider
    let server: String
    let key: SecretString?
    let model: String
    /// The server is asked to report what each reply used (an OpenAI-compatible one, once it has a price to count by).
    var countsUsage = false

    var client: any AIProviderClient {
        switch provider {
        case .anthropic: AnthropicClient(key: key, model: model)
        case .openAICompatible: OpenAICompatibleClient(server: server, key: key, model: model, countsUsage: countsUsage)
        }
    }
}

// MARK: - Keys

/// Where the AI providers' keys are kept, one per provider.
@MainActor
protocol AIChatKeyStore {
    func key(for provider: AIChat.Provider) -> SecretString?
    func setKey(_ key: String, for provider: AIChat.Provider)
    /// The server (its origin) the key was given for, kept with it; nil for a key kept before keys knew theirs.
    func server(for provider: AIChat.Provider) -> String?
    func setServer(_ server: String?, for provider: AIChat.Provider)
}

/// The keys as generic passwords in the Keychain, by provider, never in the settings.
struct AIChatKeychain: AIChatKeyStore {
    private var service: String { "\(Bundle.main.bundleIdentifier ?? "app.mn").ai-chat" }

    private func query(for provider: AIChat.Provider) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: service,
         kSecAttrAccount: provider.rawValue]
    }

    func key(for provider: AIChat.Provider) -> SecretString? {
        var query = query(for: provider)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data, !data.isEmpty else { return nil }
        return SecretString(data: data)
    }

    func setKey(_ key: String, for provider: AIChat.Provider) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            SecItemDelete(query(for: provider) as CFDictionary)
            return
        }
        let data = Data(trimmed.utf8)
        var query = query(for: provider)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            query[kSecValueData] = data
            query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
            query[kSecAttrLabel] = "Kavoom AI chat (\(provider.rawValue))"
            SecItemAdd(query as CFDictionary, nil)
        }
    }

    /// Kept in the item itself (its generic attribute), not in the settings another app could rewrite.
    func server(for provider: AIChat.Provider) -> String? {
        var query = query(for: provider)
        query[kSecReturnAttributes] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = (result as? [CFString: Any])?[kSecAttrGeneric] as? Data, !data.isEmpty else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func setServer(_ server: String?, for provider: AIChat.Provider) {
        SecItemUpdate(query(for: provider) as CFDictionary, [kSecAttrGeneric: Data((server ?? "").utf8)] as CFDictionary)
    }
}

/// Keys in memory, for tests.
final class AIChatMemoryKeys: AIChatKeyStore {
    private var keys: [AIChat.Provider: String] = [:]

    func key(for provider: AIChat.Provider) -> SecretString? { keys[provider].map(SecretString.init) }

    func setKey(_ key: String, for provider: AIChat.Provider) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        keys[provider] = trimmed.isEmpty ? nil : trimmed
        if trimmed.isEmpty { servers[provider] = nil }
    }

    private var servers: [AIChat.Provider: String] = [:]
    func server(for provider: AIChat.Provider) -> String? { servers[provider] }
    func setServer(_ server: String?, for provider: AIChat.Provider) {
        guard keys[provider] != nil else { return }
        servers[provider] = server.flatMap { $0.isEmpty ? nil : $0 }
    }
}
