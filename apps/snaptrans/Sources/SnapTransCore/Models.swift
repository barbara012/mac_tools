import Foundation

public enum LanguageCode: String, Codable, CaseIterable, Sendable, Identifiable {
    case auto = "auto"
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case en = "en"
    case ja = "ja"
    case ko = "ko"
    case fr = "fr"
    case de = "de"
    case es = "es"
    case ru = "ru"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "自动检测"
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .en: return "English"
        case .ja: return "日本語"
        case .ko: return "한국어"
        case .fr: return "Français"
        case .de: return "Deutsch"
        case .es: return "Español"
        case .ru: return "Русский"
        }
    }

    public var promptName: String {
        switch self {
        case .auto: return "auto-detected language"
        case .zhHans: return "Simplified Chinese (简体中文)"
        case .zhHant: return "Traditional Chinese (繁體中文)"
        case .en: return "English"
        case .ja: return "Japanese"
        case .ko: return "Korean"
        case .fr: return "French"
        case .de: return "German"
        case .es: return "Spanish"
        case .ru: return "Russian"
        }
    }

    public var googleCode: String {
        switch self {
        case .auto: return "auto"
        case .zhHans: return "zh-CN"
        case .zhHant: return "zh-TW"
        default: return rawValue
        }
    }

    public var speechLocale: String {
        switch self {
        case .auto, .zhHans: return "zh-CN"
        case .zhHant: return "zh-TW"
        case .en: return "en-US"
        case .ja: return "ja-JP"
        case .ko: return "ko-KR"
        case .fr: return "fr-FR"
        case .de: return "de-DE"
        case .es: return "es-ES"
        case .ru: return "ru-RU"
        }
    }

    public static var targetChoices: [LanguageCode] {
        allCases.filter { $0 != .auto }
    }
}

public enum ProviderKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case openAICompatible = "openai_compatible"
    case anthropic = "anthropic"
    case gemini = "gemini"
    case cliScript = "cli_script"
    case googleFree = "google_free"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openAICompatible: return "OpenAI 兼容"
        case .anthropic: return "Anthropic Claude"
        case .gemini: return "Google Gemini"
        case .cliScript: return "本地 CLI / 脚本"
        case .googleFree: return "Google 免费兜底"
        }
    }

    public var badgeText: String {
        switch self {
        case .openAICompatible: return "OpenAI"
        case .anthropic: return "Claude"
        case .gemini: return "Gemini"
        case .cliScript: return "CLI"
        case .googleFree: return "Free"
        }
    }

    public var supportsVision: Bool {
        switch self {
        case .openAICompatible, .anthropic, .gemini, .cliScript: return true
        case .googleFree: return false
        }
    }

    public var requiresApiKey: Bool {
        switch self {
        case .openAICompatible, .anthropic, .gemini: return true
        case .cliScript, .googleFree: return false
        }
    }
}

public struct ProviderConfig: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var kind: ProviderKind
    public var enabled: Bool
    public var baseURL: String
    public var apiKey: String
    public var model: String
    public var supportsVision: Bool
    public var temperature: Double
    public var customCommand: String // Used by .cliScript (executed via /bin/zsh -lc or direct path)
    public var extraHeaders: [String: String]

    public init(
        id: String = UUID().uuidString,
        name: String,
        kind: ProviderKind,
        enabled: Bool = true,
        baseURL: String = "",
        apiKey: String = "",
        model: String = "",
        supportsVision: Bool = false,
        temperature: Double = 0.2,
        customCommand: String = "",
        extraHeaders: [String: String] = [:]
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.enabled = enabled
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.supportsVision = supportsVision
        self.temperature = temperature
        self.customCommand = customCommand
        self.extraHeaders = extraHeaders
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        self.name = try c.decode(String.self, forKey: .name)
        self.kind = try c.decode(ProviderKind.self, forKey: .kind)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
        self.apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        self.model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        self.supportsVision = try c.decodeIfPresent(Bool.self, forKey: .supportsVision) ?? false
        self.temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? 0.2
        self.customCommand = try c.decodeIfPresent(String.self, forKey: .customCommand) ?? ""
        self.extraHeaders = try c.decodeIfPresent([String: String].self, forKey: .extraHeaders) ?? [:]
    }

    public var isConfigured: Bool {
        switch kind {
        case .googleFree:
            return true
        case .cliScript:
            return !customCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .openAICompatible:
            let hasBase = !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasModel = !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let isLocal = baseURL.contains("127.0.0.1") || baseURL.contains("localhost")
            return hasBase && hasModel && (isLocal || !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        case .anthropic, .gemini:
            return !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

public struct PromptPreset: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var icon: String
    public var systemPrompt: String
    public var isBuiltIn: Bool

    public init(id: String = UUID().uuidString, name: String, icon: String = "sparkles", systemPrompt: String, isBuiltIn: Bool = false) {
        self.id = id
        self.name = name
        self.icon = icon
        self.systemPrompt = systemPrompt
        self.isBuiltIn = isBuiltIn
    }
}

public struct HotkeyBinding: Codable, Sendable, Equatable {
    /// Carbon virtual keyCode (e.g. kVK_ANSI_S = 1, kVK_ANSI_D = 2)
    public var keyCode: UInt32
    /// Carbon modifier flags (cmdKey=256, shiftKey=512, optionKey=2048, controlKey=4096)
    public var modifiers: UInt32
    public var enabled: Bool

    public init(keyCode: UInt32, modifiers: UInt32, enabled: Bool = true) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.enabled = enabled
    }

    public var displayString: String {
        guard enabled else { return "未设置" }
        var s = ""
        if (modifiers & 4096) != 0 { s += "⌃" }
        if (modifiers & 2048) != 0 { s += "⌥" }
        if (modifiers & 512) != 0 { s += "⇧" }
        if (modifiers & 256) != 0 { s += "⌘" }
        s += Self.keyLabel(for: keyCode)
        return s
    }

    public static func keyLabel(for keyCode: UInt32) -> String {
        let map: [UInt32: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
            11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
            18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
            27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
            36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
            45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`", 51: "⌫", 53: "⎋"
        ]
        return map[keyCode] ?? "Key(\(keyCode))"
    }

    // Default bindings: Option+S (screenshot), Option+D (selection/copy), Option+Shift+D (clipboard only)
    public static let defaultScreenshot = HotkeyBinding(keyCode: 1, modifiers: 2048, enabled: true)
    public static let defaultSelection = HotkeyBinding(keyCode: 2, modifiers: 2048, enabled: true)
    public static let defaultClipboard = HotkeyBinding(keyCode: 2, modifiers: 2048 | 512, enabled: true)
}

public enum ScreenshotTranslateMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case visionOCRThenLLM = "ocr_then_llm"
    case multimodalDirect = "multimodal_direct"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .visionOCRThenLLM: return "Apple Vision 极速 OCR → 翻译"
        case .multimodalDirect: return "多模态大模型直接识图翻译"
        }
    }

    public var shortLabel: String {
        switch self {
        case .visionOCRThenLLM: return "极速 OCR"
        case .multimodalDirect: return "识图直译"
        }
    }
}

public enum TriggerSource: String, Sendable, Equatable {
    case screenshotOCR = "截图 OCR"
    case screenshotVision = "识图直译"
    case selection = "划词翻译"
    case clipboard = "剪贴板"
    case manual = "手动输入"
}

public struct AppConfig: Codable, Sendable, Equatable {
    public var providers: [ProviderConfig]
    public var prompts: [PromptPreset]
    public var activePromptId: String
    public var sourceLanguage: LanguageCode
    public var primaryTargetLanguage: LanguageCode
    public var secondaryTargetLanguage: LanguageCode
    public var screenshotMode: ScreenshotTranslateMode
    public var screenshotHotkey: HotkeyBinding
    public var selectionHotkey: HotkeyBinding
    public var clipboardHotkey: HotkeyBinding
    public var autoCopyResult: Bool
    public var launchAtLogin: Bool
    public var showSourceExpanded: Bool

    public init(
        providers: [ProviderConfig] = ConfigStore.defaultProviders(),
        prompts: [PromptPreset] = ConfigStore.defaultPrompts(),
        activePromptId: String = "accurate",
        sourceLanguage: LanguageCode = .auto,
        primaryTargetLanguage: LanguageCode = .zhHans,
        secondaryTargetLanguage: LanguageCode = .en,
        screenshotMode: ScreenshotTranslateMode = .visionOCRThenLLM,
        screenshotHotkey: HotkeyBinding = .defaultScreenshot,
        selectionHotkey: HotkeyBinding = .defaultSelection,
        clipboardHotkey: HotkeyBinding = .defaultClipboard,
        autoCopyResult: Bool = false,
        launchAtLogin: Bool = false,
        showSourceExpanded: Bool = true
    ) {
        self.providers = providers
        self.prompts = prompts
        self.activePromptId = activePromptId
        self.sourceLanguage = sourceLanguage
        self.primaryTargetLanguage = primaryTargetLanguage
        self.secondaryTargetLanguage = secondaryTargetLanguage
        self.screenshotMode = screenshotMode
        self.screenshotHotkey = screenshotHotkey
        self.selectionHotkey = selectionHotkey
        self.clipboardHotkey = clipboardHotkey
        self.autoCopyResult = autoCopyResult
        self.launchAtLogin = launchAtLogin
        self.showSourceExpanded = showSourceExpanded
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppConfig()
        self.providers = try c.decodeIfPresent([ProviderConfig].self, forKey: .providers) ?? d.providers
        self.prompts = try c.decodeIfPresent([PromptPreset].self, forKey: .prompts) ?? d.prompts
        self.activePromptId = try c.decodeIfPresent(String.self, forKey: .activePromptId) ?? d.activePromptId
        self.sourceLanguage = try c.decodeIfPresent(LanguageCode.self, forKey: .sourceLanguage) ?? d.sourceLanguage
        self.primaryTargetLanguage = try c.decodeIfPresent(LanguageCode.self, forKey: .primaryTargetLanguage) ?? d.primaryTargetLanguage
        self.secondaryTargetLanguage = try c.decodeIfPresent(LanguageCode.self, forKey: .secondaryTargetLanguage) ?? d.secondaryTargetLanguage
        self.screenshotMode = try c.decodeIfPresent(ScreenshotTranslateMode.self, forKey: .screenshotMode) ?? d.screenshotMode
        self.screenshotHotkey = try c.decodeIfPresent(HotkeyBinding.self, forKey: .screenshotHotkey) ?? d.screenshotHotkey
        self.selectionHotkey = try c.decodeIfPresent(HotkeyBinding.self, forKey: .selectionHotkey) ?? d.selectionHotkey
        self.clipboardHotkey = try c.decodeIfPresent(HotkeyBinding.self, forKey: .clipboardHotkey) ?? d.clipboardHotkey
        self.autoCopyResult = try c.decodeIfPresent(Bool.self, forKey: .autoCopyResult) ?? d.autoCopyResult
        self.launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? d.launchAtLogin
        self.showSourceExpanded = try c.decodeIfPresent(Bool.self, forKey: .showSourceExpanded) ?? d.showSourceExpanded
    }
}

public struct TranslationRequest: Sendable {
    public var text: String
    public var imageJPEGData: Data?
    public var sourceLanguage: LanguageCode
    public var targetLanguage: LanguageCode
    public var systemPrompt: String

    public init(
        text: String,
        imageJPEGData: Data? = nil,
        sourceLanguage: LanguageCode,
        targetLanguage: LanguageCode,
        systemPrompt: String
    ) {
        self.text = text
        self.imageJPEGData = imageJPEGData
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.systemPrompt = systemPrompt
    }
}
