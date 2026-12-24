import Foundation

public final class ConfigStore: @unchecked Sendable {
    public let supportDir: URL
    private let configURL: URL
    private let lock = NSLock()
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private let decoder = JSONDecoder()

    public init(baseDir: URL? = nil) {
        let appSupport = baseDir ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.supportDir = appSupport.appendingPathComponent("SnapTrans", isDirectory: true)
        self.configURL = supportDir.appendingPathComponent("config.json")
        let fm = FileManager.default
        try? fm.createDirectory(at: supportDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: supportDir.path)
    }

    public func load() -> AppConfig {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? Data(contentsOf: configURL),
           let decoded = try? decoder.decode(AppConfig.self, from: data) {
            var cfg = decoded
            if cfg.providers.isEmpty { cfg.providers = Self.defaultProviders() }
            if cfg.prompts.isEmpty { cfg.prompts = Self.defaultPrompts() }
            return cfg
        }
        let def = AppConfig()
        saveUnlocked(def)
        return def
    }

    public func save(_ config: AppConfig) {
        lock.lock()
        defer { lock.unlock() }
        saveUnlocked(config)
    }

    private func saveUnlocked(_ config: AppConfig) {
        if let data = try? encoder.encode(config) {
            try? data.write(to: configURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)
        }
    }

    // MARK: - Built-in Provider Templates & Prompts

    public static func defaultProviders() -> [ProviderConfig] {
        [
            ProviderConfig(
                id: "openai-default",
                name: "OpenAI / 兼容接口",
                kind: .openAICompatible,
                enabled: false,
                baseURL: "https://api.openai.com/v1",
                apiKey: "",
                model: "gpt-4o-mini",
                supportsVision: true,
                temperature: 0.2
            ),
            ProviderConfig(
                id: "deepseek-default",
                name: "DeepSeek",
                kind: .openAICompatible,
                enabled: false,
                baseURL: "https://api.deepseek.com/v1",
                apiKey: "",
                model: "deepseek-chat",
                supportsVision: false,
                temperature: 0.2
            ),
            ProviderConfig(
                id: "claude-default",
                name: "Anthropic Claude",
                kind: .anthropic,
                enabled: false,
                baseURL: "https://api.anthropic.com/v1",
                apiKey: "",
                model: "claude-sonnet-4-5",
                supportsVision: true,
                temperature: 0.2
            ),
            ProviderConfig(
                id: "gemini-default",
                name: "Google Gemini",
                kind: .gemini,
                enabled: false,
                baseURL: "https://generativelanguage.googleapis.com/v1beta",
                apiKey: "",
                model: "gemini-2.5-flash",
                supportsVision: true,
                temperature: 0.2
            ),
            ProviderConfig(
                id: "google-free-fallback",
                name: "Google 免费翻译",
                kind: .googleFree,
                enabled: true,
                supportsVision: false
            )
        ]
    }

    public static func templateProvider(for preset: String) -> ProviderConfig {
        switch preset {
        case "openai":
            return ProviderConfig(
                name: "OpenAI",
                kind: .openAICompatible,
                enabled: true,
                baseURL: "https://api.openai.com/v1",
                model: "gpt-4o-mini",
                supportsVision: true
            )
        case "deepseek":
            return ProviderConfig(
                name: "DeepSeek",
                kind: .openAICompatible,
                enabled: true,
                baseURL: "https://api.deepseek.com/v1",
                model: "deepseek-chat",
                supportsVision: false
            )
        case "claude":
            return ProviderConfig(
                name: "Claude",
                kind: .anthropic,
                enabled: true,
                baseURL: "https://api.anthropic.com/v1",
                model: "claude-sonnet-4-5",
                supportsVision: true
            )
        case "gemini":
            return ProviderConfig(
                name: "Gemini",
                kind: .gemini,
                enabled: true,
                baseURL: "https://generativelanguage.googleapis.com/v1beta",
                model: "gemini-2.5-flash",
                supportsVision: true
            )
        case "ollama":
            return ProviderConfig(
                name: "Ollama 本地模型",
                kind: .openAICompatible,
                enabled: true,
                baseURL: "http://127.0.0.1:11434/v1",
                model: "qwen2.5:7b",
                supportsVision: false
            )
        case "cli":
            return ProviderConfig(
                name: "自定义 CLI 插件",
                kind: .cliScript,
                enabled: true,
                supportsVision: true,
                customCommand: "cat"
            )
        default:
            return ProviderConfig(
                name: "自定义 OpenAI 兼容",
                kind: .openAICompatible,
                enabled: true,
                baseURL: "https://api.openai.com/v1",
                model: "gpt-4o-mini",
                supportsVision: true
            )
        }
    }

    public static func defaultPrompts() -> [PromptPreset] {
        [
            PromptPreset(
                id: "accurate",
                name: "精准翻译",
                icon: "character.book.closed",
                systemPrompt: """
                You are a professional translator. Translate the user's content into {{target_lang}} accurately, naturally, and concisely.
                Rules:
                - Output ONLY the translation itself with no explanations, prefixes, or markdown fences unless present in the original text.
                - Preserve line breaks, code identifiers, CLI flags, URLs, and technical terms cleanly.
                """,
                isBuiltIn: true
            ),
            PromptPreset(
                id: "tech",
                name: "技术文档",
                icon: "chevron.left.forwardslash.chevron.right",
                systemPrompt: """
                You are a senior software engineer translating technical documentation, UI strings, error logs, or code comments into {{target_lang}}.
                Rules:
                - Keep code symbols, API names, file paths, command flags, and standard industry terminology (e.g. Kubernetes, Mutex, Webhook, Middleware) accurate and idiomatic.
                - Output ONLY the clean translation. If the input is a cryptic compiler/runtime error, add one concise sentence explaining the root cause after a blank line.
                """,
                isBuiltIn: true
            ),
            PromptPreset(
                id: "polish",
                name: "地道润色",
                icon: "wand.and.stars",
                systemPrompt: """
                You are a native {{target_lang}} editor. Translate and polish the user's text into fluent, idiomatic, natural {{target_lang}} suitable for professional communication (Slack, PR reviews, emails, docs).
                Output ONLY the polished translation without meta commentary.
                """,
                isBuiltIn: true
            ),
            PromptPreset(
                id: "dictionary",
                name: "词汇详解",
                icon: "text.magnifyingglass",
                systemPrompt: """
                You are a concise bilingual dictionary & language tutor translating into {{target_lang}}.
                - If the input is a single word or short phrase: provide phonetic/IPA (if applicable), part of speech, core meanings, and 1–2 practical example sentences.
                - If the input is a sentence or paragraph: give the natural translation first, followed by brief notes on key idioms or technical terms.
                Keep formatting clean and scannable.
                """,
                isBuiltIn: true
            )
        ]
    }
}
