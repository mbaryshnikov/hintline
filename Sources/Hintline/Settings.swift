import Foundation
import HintCardsCore
import Security

enum BackendKind: String, CaseIterable, Identifiable {
    case ollama
    case openAI

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ollama: return L("settings.ollama_local_model")
        case .openAI: return L("settings.openai_compatible_api")
        }
    }
}

/// All UserDefaults keys and their defaults live here, so @AppStorage and the
/// translator always agree on the same values.
enum Defaults {
    static let backend = "backend"
    static let ollamaURL = "ollamaURL"
    static let ollamaModel = "ollamaModel"
    static let openAIURL = "openAIURL"
    static let openAIModel = "openAIModel"
    static let sourceLang = "sourceLang"
    static let targetLang = "targetLang"
    static let disableThinking = "disableThinking"
    static let temperature = "temperature"
    static let prefetchNext = "prefetchNext"
    static let fontSize = "fontSize"
    static let showOriginal = "showOriginal"
    static let showNotes = "showNotes"
    static let markKnown = "markKnown"          // green ✓ after words that already have a card
    static let selfCheck = "selfCheck"        // self-check: translations hidden until clicked
    /// true: original → with hints → grammar notes; false: classic order (with hints → original → notes).
    static let originalFirst = "originalFirst"
    /// The reader's level (CEFR) and how detailed the notes are; both go into the prompt and the cache key.
    static let learnerLevel = "learnerLevel"
    static let notesDetail = "notesDetail"
    static let chunkSize = "chunkSize"
    static let customLanguages = "customLanguages"
    static let reasoningEffort = "reasoningEffort"
    static let maxTokens = "maxTokens"
    static let jsonMode = "jsonMode"
    static let fallbackModels = "fallbackModels"
    static let rpmLimit = "rpmLimit"
    static let lastFile = "lastFile"
    static let lastPages = "lastPages"

    /// Normal text size of the translation pane (new installs and "default size").
    static let defaultFontSize = 16.0
    static let defaultOllamaURL = "http://127.0.0.1:11434"
    static let defaultOllamaModel = "qwen3:14b"
    static let defaultOpenAIURL = "https://generativelanguage.googleapis.com/v1beta/openai"   // Google AI Studio
    static let defaultOpenAIModel = "models/gemini-3.6-flash"
    static let defaultFallbackModels = "gemini-3.5-flash-lite, gemma-4-26b-a4b-it"

    static func register() {
        UserDefaults.standard.register(defaults: [
            backend: BackendKind.openAI.rawValue,      // Google AI Studio (the user's own key)
            ollamaURL: defaultOllamaURL,
            ollamaModel: defaultOllamaModel,
            openAIURL: defaultOpenAIURL,
            openAIModel: defaultOpenAIModel,
            sourceLang: "de",
            targetLang: "ru",
            disableThinking: true,
            temperature: 0.2,
            prefetchNext: true,
            fontSize: defaultFontSize,
            showOriginal: true,
            showNotes: true,
            originalFirst: true,
            learnerLevel: "B2",
            notesDetail: "detailed",
            "speechRate": 0.9,
            "ttsBackend": "embedded",
            chunkSize: 550,
            customLanguages: "",
            reasoningEffort: "low",
            maxTokens: 0,
            jsonMode: true,
            fallbackModels: defaultFallbackModels,
            rpmLimit: 5,
        ])
    }
}

struct TranslatorConfig {
    var backend: BackendKind
    var baseURL: String
    var model: String
    var apiKey: String
    var disableThinking: Bool
    var temperature: Double
    /// OpenAI-compatible only: "" = do not send, otherwise minimal / low / medium / high.
    var reasoningEffort: String = ""
    /// 0 = do not send max_tokens.
    var maxTokens: Int = 0
    var jsonMode: Bool = true
    /// Tried in order when the main model is rate-limited (429).
    var fallbackModels: [String] = []
    /// Requests per minute allowed per model; 0 = no limit.
    var rpmLimit: Int = 0
    /// Further services (Groq, OpenRouter, a local Ollama…), tried after the main one, in this order.
    var extraProviders: [Endpoint] = []

    /// Main model first, then the backups.
    var modelChain: [String] {
        var seen = Set<String>()
        return ([model] + fallbackModels).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// One service a request can go to.
    struct Endpoint: Equatable {
        var name: String
        var baseURL: String
        var apiKey: String
        var models: [String]
        var isMain: Bool
    }

    /// One try in the chain: this model at this service.
    struct Step: Equatable {
        var endpoint: Endpoint
        var model: String
        /// The main service keeps the bare model name (so its old pauses still count);
        /// other services are told apart by their address.
        var limiterKey: String { endpoint.isMain ? model : endpoint.baseURL + "#" + model }
        /// As shown in the log and the status line.
        var displayName: String { endpoint.isMain ? model : endpoint.name + " · " + model }
    }

    /// Something to call: the Ollama model, or at least one model at one of the services.
    var hasModel: Bool { backend == .ollama ? !model.isEmpty : !steps.isEmpty }

    var mainEndpoint: Endpoint {
        Endpoint(name: "", baseURL: baseURL, apiKey: apiKey, models: modelChain, isMain: true)
    }

    /// Every try in order: the main service's models, then each further service's models.
    var steps: [Step] {
        var list = mainEndpoint.models.map { Step(endpoint: mainEndpoint, model: $0) }
        for e in extraProviders { list += e.models.map { Step(endpoint: e, model: $0) } }
        var seen = Set<String>()
        return list.filter { seen.insert($0.limiterKey).inserted }
    }

    static func current() -> TranslatorConfig {
        let d = UserDefaults.standard
        let backend = BackendKind(rawValue: d.string(forKey: Defaults.backend) ?? "") ?? .ollama
        switch backend {
        case .ollama:
            return TranslatorConfig(
                backend: backend,
                baseURL: d.string(forKey: Defaults.ollamaURL) ?? Defaults.defaultOllamaURL,
                model: d.string(forKey: Defaults.ollamaModel) ?? Defaults.defaultOllamaModel,
                apiKey: "",
                disableThinking: d.bool(forKey: Defaults.disableThinking),
                temperature: d.double(forKey: Defaults.temperature))
        case .openAI:
            let fallbacks = (d.string(forKey: Defaults.fallbackModels) ?? "")
                .split(whereSeparator: { $0 == "," || $0 == "\n" })
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            return TranslatorConfig(
                backend: backend,
                baseURL: d.string(forKey: Defaults.openAIURL) ?? Defaults.defaultOpenAIURL,
                model: (d.string(forKey: Defaults.openAIModel) ?? "").trimmingCharacters(in: .whitespaces),
                apiKey: Keychain.get(account: "openAIKey") ?? "",
                disableThinking: d.bool(forKey: Defaults.disableThinking),
                temperature: d.double(forKey: Defaults.temperature),
                reasoningEffort: d.string(forKey: Defaults.reasoningEffort) ?? "",
                maxTokens: d.integer(forKey: Defaults.maxTokens),
                jsonMode: d.bool(forKey: Defaults.jsonMode),
                fallbackModels: fallbacks,
                rpmLimit: d.integer(forKey: Defaults.rpmLimit),
                extraProviders: ExtraProviders.load().filter(\.enabled).compactMap { $0.endpoint() })
        }
    }

    /// Part of the cache key: a different model or backend gives a different translation.
    var cacheIdentity: String { "\(backend.rawValue)|\(baseURL)|\(model)" }
}

/// A further AI service with an OpenAI-compatible API (Groq, OpenRouter, NVIDIA, a local Ollama…).
/// Stored in UserDefaults; its key lives in the Keychain under `keyAccount`.
struct ExtraProvider: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var baseURL: String
    /// Comma-separated, tried in this order.
    var models: String
    var enabled: Bool = true

    var keyAccount: String { "provider." + id }

    var modelList: [String] {
        models.split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// nil when there is nothing to call (no address or no model).
    func endpoint() -> TranslatorConfig.Endpoint? {
        let base = baseURL.trimmingCharacters(in: .whitespaces)
        guard !base.isEmpty, !modelList.isEmpty else { return nil }
        let key = (Keychain.get(account: keyAccount) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return TranslatorConfig.Endpoint(name: name.isEmpty ? (URL(string: base)?.host ?? base) : name,
                                         baseURL: base, apiKey: key, models: modelList, isMain: false)
    }
}

enum ExtraProviders {
    static let storeKey = "extraProviders"

    static func load() -> [ExtraProvider] {
        guard let data = UserDefaults.standard.data(forKey: storeKey),
              let list = try? JSONDecoder().decode([ExtraProvider].self, from: data) else { return [] }
        return list
    }

    static func save(_ list: [ExtraProvider]) {
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: storeKey) }
    }

    /// Ready-made entries; the user only adds the key (and picks models from the list).
    static let presets: [ExtraProvider] = [
        ExtraProvider(name: "Groq", baseURL: "https://api.groq.com/openai/v1", models: "openai/gpt-oss-120b"),
        ExtraProvider(name: "OpenRouter", baseURL: "https://openrouter.ai/api/v1", models: ""),
        ExtraProvider(name: "NVIDIA", baseURL: "https://integrate.api.nvidia.com/v1", models: ""),
        ExtraProvider(name: "Ollama", baseURL: "http://localhost:11434/v1", models: ""),
    ]
}

/// Minimal Keychain wrapper for the API key (never stored in UserDefaults).
enum Keychain {
    private static let service = "Hintline"

    static func get(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String, account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        // only on this Mac, only while it is unlocked; never synced to other devices
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}
