import Foundation

// MARK: - Squirrel Appearance & Theme Models

public enum CandidateListLayout: String, CaseIterable, Identifiable, Codable, Sendable {
    case linear = "linear"
    case stacked = "stacked"

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .linear: return "横向排列（现代推荐）"
        case .stacked: return "纵向列表（经典）"
        }
    }
}

public enum TextOrientation: String, CaseIterable, Identifiable, Codable, Sendable {
    case horizontal = "horizontal"
    case vertical = "vertical"

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .horizontal: return "横排文字"
        case .vertical: return "竖排文字"
        }
    }
}

public enum SquirrelNotificationMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case appropriate = "appropriate"
    case always = "always"
    case never = "never"

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .appropriate: return "智能提示（默认）"
        case .always: return "总是提示"
        case .never: return "静默不提示"
        }
    }
}

public enum KeyboardLayoutChoice: String, CaseIterable, Identifiable, Codable, Sendable {
    case last = "last"
    case `default` = "default"
    case abc = "com.apple.keylayout.ABC"
    case us = "com.apple.keylayout.US"

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .last: return "跟随上次使用的西文键盘（默认）"
        case .default: return "系统默认美式键盘 (ABC)"
        case .abc: return "ABC (com.apple.keylayout.ABC)"
        case .us: return "U.S. (com.apple.keylayout.US)"
        }
    }
}

public struct SquirrelColorScheme: Identifiable, Equatable, Codable, Sendable {
    public var id: String
    public var name: String
    public var author: String
    public var isSystemPreset: Bool
    public var isStudioCurated: Bool
    public var isDarkRecommended: Bool

    public var colorSpace: String?
    public var backColor: RimeRGBA
    public var borderColor: RimeRGBA?
    public var textColor: RimeRGBA
    public var hilitedTextColor: RimeRGBA
    public var hilitedBackColor: RimeRGBA?
    public var candidateTextColor: RimeRGBA
    public var hilitedCandidateTextColor: RimeRGBA
    public var hilitedCandidateBackColor: RimeRGBA
    public var hilitedCandidateLabelColor: RimeRGBA?
    public var labelColor: RimeRGBA?
    public var commentTextColor: RimeRGBA?
    public var hilitedCommentTextColor: RimeRGBA?

    // Optional scheme-level style overrides (e.g. clean_white / mojave_dark)
    public var preferredLayout: CandidateListLayout?
    public var preferredCornerRadius: Double?
    public var preferredHilitedCornerRadius: Double?
    public var preferredBorderHeight: Double?
    public var preferredBorderWidth: Double?
    public var preferredFontFace: String?
    public var preferredFontPoint: Double?
    public var preferredLabelFontPoint: Double?
    public var preferredCandidateFormat: String?

    public init(
        id: String,
        name: String,
        author: String = "",
        isSystemPreset: Bool = false,
        isStudioCurated: Bool = false,
        isDarkRecommended: Bool = false,
        colorSpace: String? = nil,
        backColor: RimeRGBA,
        borderColor: RimeRGBA? = nil,
        textColor: RimeRGBA,
        hilitedTextColor: RimeRGBA,
        hilitedBackColor: RimeRGBA? = nil,
        candidateTextColor: RimeRGBA,
        hilitedCandidateTextColor: RimeRGBA,
        hilitedCandidateBackColor: RimeRGBA,
        hilitedCandidateLabelColor: RimeRGBA? = nil,
        labelColor: RimeRGBA? = nil,
        commentTextColor: RimeRGBA? = nil,
        hilitedCommentTextColor: RimeRGBA? = nil,
        preferredLayout: CandidateListLayout? = nil,
        preferredCornerRadius: Double? = nil,
        preferredHilitedCornerRadius: Double? = nil,
        preferredBorderHeight: Double? = nil,
        preferredBorderWidth: Double? = nil,
        preferredFontFace: String? = nil,
        preferredFontPoint: Double? = nil,
        preferredLabelFontPoint: Double? = nil,
        preferredCandidateFormat: String? = nil
    ) {
        self.id = id
        self.name = name
        self.author = author
        self.isSystemPreset = isSystemPreset
        self.isStudioCurated = isStudioCurated
        self.isDarkRecommended = isDarkRecommended
        self.colorSpace = colorSpace
        self.backColor = backColor
        self.borderColor = borderColor
        self.textColor = textColor
        self.hilitedTextColor = hilitedTextColor
        self.hilitedBackColor = hilitedBackColor
        self.candidateTextColor = candidateTextColor
        self.hilitedCandidateTextColor = hilitedCandidateTextColor
        self.hilitedCandidateBackColor = hilitedCandidateBackColor
        self.hilitedCandidateLabelColor = hilitedCandidateLabelColor
        self.labelColor = labelColor
        self.commentTextColor = commentTextColor
        self.hilitedCommentTextColor = hilitedCommentTextColor
        self.preferredLayout = preferredLayout
        self.preferredCornerRadius = preferredCornerRadius
        self.preferredHilitedCornerRadius = preferredHilitedCornerRadius
        self.preferredBorderHeight = preferredBorderHeight
        self.preferredBorderWidth = preferredBorderWidth
        self.preferredFontFace = preferredFontFace
        self.preferredFontPoint = preferredFontPoint
        self.preferredLabelFontPoint = preferredLabelFontPoint
        self.preferredCandidateFormat = preferredCandidateFormat
    }

    /// Four modern, high-craft curated themes bundled by RimeStudio (written into `preset_color_schemes`
    /// only when selected or customized).
    public static let studioCuratedThemes: [SquirrelColorScheme] = [
        SquirrelColorScheme(
            id: "rimestudio_wechat_light",
            name: "微信极简·浅白",
            author: "RimeStudio",
            isSystemPreset: false,
            isStudioCurated: true,
            isDarkRecommended: false,
            colorSpace: "display_p3",
            backColor: RimeRGBA(hexRGB: 0xFFFFFF, alpha: 0.98),
            borderColor: RimeRGBA(hexRGB: 0xE6E8EB),
            textColor: RimeRGBA(hexRGB: 0x7A7E85),
            hilitedTextColor: RimeRGBA(hexRGB: 0x1D1F23),
            hilitedBackColor: RimeRGBA(hexRGB: 0xFFFFFF, alpha: 0.0),
            candidateTextColor: RimeRGBA(hexRGB: 0x22252A),
            hilitedCandidateTextColor: RimeRGBA(hexRGB: 0xFFFFFF),
            hilitedCandidateBackColor: RimeRGBA(hexRGB: 0x07C160),
            hilitedCandidateLabelColor: RimeRGBA(hexRGB: 0xE2FBE9),
            labelColor: RimeRGBA(hexRGB: 0x999FA8),
            commentTextColor: RimeRGBA(hexRGB: 0x999FA8),
            hilitedCommentTextColor: RimeRGBA(hexRGB: 0xE2FBE9),
            preferredLayout: .linear,
            preferredCornerRadius: 10,
            preferredHilitedCornerRadius: 7,
            preferredBorderHeight: 6,
            preferredBorderWidth: 8,
            preferredFontFace: "PingFangSC-Regular",
            preferredFontPoint: 16,
            preferredLabelFontPoint: 13,
            preferredCandidateFormat: "[label] [candidate] [comment]"
        ),
        SquirrelColorScheme(
            id: "rimestudio_wechat_dark",
            name: "微信极简·暗夜",
            author: "RimeStudio",
            isSystemPreset: false,
            isStudioCurated: true,
            isDarkRecommended: true,
            colorSpace: "display_p3",
            backColor: RimeRGBA(hexRGB: 0x1E1F22, alpha: 0.97),
            borderColor: RimeRGBA(hexRGB: 0x32343A),
            textColor: RimeRGBA(hexRGB: 0x8E939D),
            hilitedTextColor: RimeRGBA(hexRGB: 0xF2F4F7),
            hilitedBackColor: RimeRGBA(hexRGB: 0x1E1F22, alpha: 0.0),
            candidateTextColor: RimeRGBA(hexRGB: 0xE4E7EC),
            hilitedCandidateTextColor: RimeRGBA(hexRGB: 0xFFFFFF),
            hilitedCandidateBackColor: RimeRGBA(hexRGB: 0x28B751),
            hilitedCandidateLabelColor: RimeRGBA(hexRGB: 0xD9F8E2),
            labelColor: RimeRGBA(hexRGB: 0x7A7F8A),
            commentTextColor: RimeRGBA(hexRGB: 0x7A7F8A),
            hilitedCommentTextColor: RimeRGBA(hexRGB: 0xD9F8E2),
            preferredLayout: .linear,
            preferredCornerRadius: 10,
            preferredHilitedCornerRadius: 7,
            preferredBorderHeight: 6,
            preferredBorderWidth: 8,
            preferredFontFace: "PingFangSC-Regular",
            preferredFontPoint: 16,
            preferredLabelFontPoint: 13,
            preferredCandidateFormat: "[label] [candidate] [comment]"
        ),
        SquirrelColorScheme(
            id: "rimestudio_apple_light",
            name: "macOS 清透白",
            author: "RimeStudio",
            isSystemPreset: false,
            isStudioCurated: true,
            isDarkRecommended: false,
            colorSpace: "display_p3",
            backColor: RimeRGBA(hexRGB: 0xFAFAFC, alpha: 0.96),
            borderColor: RimeRGBA(hexRGB: 0xE2E4E9),
            textColor: RimeRGBA(hexRGB: 0x6E737D),
            hilitedTextColor: RimeRGBA(hexRGB: 0x16181D),
            hilitedBackColor: RimeRGBA(hexRGB: 0xFAFAFC, alpha: 0.0),
            candidateTextColor: RimeRGBA(hexRGB: 0x1D1F24),
            hilitedCandidateTextColor: RimeRGBA(hexRGB: 0xFFFFFF),
            hilitedCandidateBackColor: RimeRGBA(hexRGB: 0x007AFF),
            hilitedCandidateLabelColor: RimeRGBA(hexRGB: 0xDCEBFF),
            labelColor: RimeRGBA(hexRGB: 0x989DA7),
            commentTextColor: RimeRGBA(hexRGB: 0x989DA7),
            hilitedCommentTextColor: RimeRGBA(hexRGB: 0xDCEBFF),
            preferredLayout: .linear,
            preferredCornerRadius: 10,
            preferredHilitedCornerRadius: 7,
            preferredBorderHeight: 5,
            preferredBorderWidth: 7,
            preferredFontFace: "PingFangSC-Regular",
            preferredFontPoint: 16,
            preferredLabelFontPoint: 13,
            preferredCandidateFormat: "[label] [candidate] [comment]"
        ),
        SquirrelColorScheme(
            id: "rimestudio_apple_dark",
            name: "Apple Pro Dark",
            author: "RimeStudio",
            isSystemPreset: false,
            isStudioCurated: true,
            isDarkRecommended: true,
            colorSpace: "display_p3",
            backColor: RimeRGBA(hexRGB: 0x18181A, alpha: 0.97),
            borderColor: RimeRGBA(hexRGB: 0x2E2E33),
            textColor: RimeRGBA(hexRGB: 0x8E8E93),
            hilitedTextColor: RimeRGBA(hexRGB: 0xF5F5F7),
            hilitedBackColor: RimeRGBA(hexRGB: 0x18181A, alpha: 0.0),
            candidateTextColor: RimeRGBA(hexRGB: 0xEBEBF0),
            hilitedCandidateTextColor: RimeRGBA(hexRGB: 0xFFFFFF),
            hilitedCandidateBackColor: RimeRGBA(hexRGB: 0x3A3A40),
            hilitedCandidateLabelColor: RimeRGBA(hexRGB: 0x30D158),
            labelColor: RimeRGBA(hexRGB: 0x6E6E73),
            commentTextColor: RimeRGBA(hexRGB: 0x6E6E73),
            hilitedCommentTextColor: RimeRGBA(hexRGB: 0xAEAEB2),
            preferredLayout: .linear,
            preferredCornerRadius: 10,
            preferredHilitedCornerRadius: 7,
            preferredBorderHeight: 6,
            preferredBorderWidth: 8,
            preferredFontFace: "PingFangSC-Regular",
            preferredFontPoint: 16,
            preferredLabelFontPoint: 13,
            preferredCandidateFormat: "[label] [candidate] [comment]"
        )
    ]
}

public struct SquirrelStyleConfig: Equatable, Codable, Sendable {
    public var colorScheme: String = "rimestudio_wechat_light"
    public var colorSchemeDark: String = "rimestudio_wechat_dark"
    public var useSeparateDarkScheme: Bool = true
    public var candidateListLayout: CandidateListLayout = .linear
    public var textOrientation: TextOrientation = .horizontal
    public var inlinePreedit: Bool = true
    public var inlineCandidate: Bool = false
    public var memorizeSize: Bool = true
    public var translucency: Bool = false
    public var mutualExclusive: Bool = false
    public var showPaging: Bool = false

    public var cornerRadius: Double = 10
    public var hilitedCornerRadius: Double = 7
    public var borderHeight: Double = 6
    public var borderWidth: Double = 8
    public var lineSpacing: Double = 5
    public var spacing: Double = 8
    public var shadowSize: Double = 0
    public var baseOffset: Double = 0

    public var candidateFormat: String = "[label] [candidate] [comment]"
    public var fontFace: String = "PingFangSC-Regular"
    public var fontPoint: Double = 16
    public var labelFontFace: String = ""
    public var labelFontPoint: Double = 13
    public var commentFontFace: String = ""
    public var commentFontPoint: Double = 13

    public init() {}
}

public enum AppInlineMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case inheritGlobal = "inherit"
    case forceInline = "inline"
    case forceNoInline = "no_inline"

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .inheritGlobal: return "跟随全局"
        case .forceInline: return "强制行内编辑"
        case .forceNoInline: return "禁用行内编辑"
        }
    }
}

public struct SquirrelAppOption: Identifiable, Equatable, Codable, Sendable {
    public var id: String { bundleID }
    public var bundleID: String
    public var asciiMode: Bool
    public var inlineMode: AppInlineMode
    public var vimMode: Bool
    public var isSystemDefault: Bool

    public init(
        bundleID: String,
        asciiMode: Bool = true,
        inlineMode: AppInlineMode = .inheritGlobal,
        vimMode: Bool = false,
        isSystemDefault: Bool = false
    ) {
        self.bundleID = bundleID
        self.asciiMode = asciiMode
        self.inlineMode = inlineMode
        self.vimMode = vimMode
        self.isSystemDefault = isSystemDefault
    }
}

public struct SquirrelCustomConfig: Equatable, Codable, Sendable {
    public var keyboardLayout: String = "last"
    public var showNotificationsWhen: SquirrelNotificationMode = .appropriate
    public var showStatusIcon: Bool = true
    public var chordDuration: Double = 0.1
    public var style: SquirrelStyleConfig = SquirrelStyleConfig()
    /// Custom or Studio-curated color schemes persisted into `squirrel.custom.yaml`.
    public var customColorSchemes: [SquirrelColorScheme] = []
    /// User-defined per-app options persisted into `squirrel.custom.yaml`.
    public var appOptions: [SquirrelAppOption] = []
    /// Unmanaged raw YAML `patch:` keys preserved verbatim on round-trip save.
    public var preservedPatchEntries: [String: String] = [:]

    public init() {}
}

// MARK: - Rime Default Config Models (`default.custom.yaml`)

public enum AsciiSwitchAction: String, CaseIterable, Identifiable, Codable, Sendable {
    case inlineAscii = "inline_ascii"
    case commitCode = "commit_code"
    case commitText = "commit_text"
    case clear = "clear"
    case noop = "noop"

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .inlineAscii: return "行内临时英文（推荐）"
        case .commitCode: return "编码上屏并切英文"
        case .commitText: return "候选词上屏并切英文"
        case .clear: return "清空编码并切英文"
        case .noop: return "禁用此键切换"
        }
    }
}

public struct AsciiComposerConfig: Equatable, Codable, Sendable {
    public var goodOldCapsLock: Bool = true
    public var inlineUppercase: Bool = false
    public var inlineKeypad: Bool = false
    public var shiftL: AsciiSwitchAction = .inlineAscii
    public var shiftR: AsciiSwitchAction = .commitText
    public var controlL: AsciiSwitchAction = .noop
    public var controlR: AsciiSwitchAction = .noop
    public var capsLock: AsciiSwitchAction = .clear

    public init() {}
}

public struct KeyBinderToggles: Equatable, Codable, Sendable {
    public var pagingWithMinusEqual: Bool = true
    public var pagingWithCommaPeriod: Bool = true
    public var pagingWithBrackets: Bool = false
    public var emacsEditing: Bool = true
    public var numberedModeSwitch: Bool = true

    public init() {}
}

public struct RimeDefaultConfig: Equatable, Codable, Sendable {
    /// Ordered enabled schema IDs written to `patch/schema_list`. Empty means inherit Squirrel defaults.
    public var enabledSchemas: [String] = []
    public var pageSize: Int = 7
    public var switcherHotkeys: [String] = ["Control+grave", "Control+Shift+grave", "F4"]
    public var switcherCaption: String = "〔方案选单〕"
    public var asciiComposer: AsciiComposerConfig = AsciiComposerConfig()
    public var keyBinder: KeyBinderToggles = KeyBinderToggles()
    /// Unmanaged raw YAML `patch:` keys preserved verbatim on round-trip save.
    public var preservedPatchEntries: [String: String] = [:]

    public init() {}
}

// MARK: - Discovered Schema, Installation & Backup Models

public struct RimeSchemaInfo: Identifiable, Equatable, Codable, Sendable {
    public var id: String { schemaID }
    public var schemaID: String
    public var name: String
    public var version: String
    public var description: String
    public var source: SchemaSource
    public var filePath: String

    public enum SchemaSource: String, Codable, Sendable {
        case userDirectory = "用户目录"
        case sharedSupport = "系统内置"
    }

    public init(
        schemaID: String,
        name: String,
        version: String = "",
        description: String = "",
        source: SchemaSource,
        filePath: String
    ) {
        self.schemaID = schemaID
        self.name = name
        self.version = version
        self.description = description
        self.source = source
        self.filePath = filePath
    }
}

public struct RimeInstallationInfo: Equatable, Codable, Sendable {
    public var distributionName: String = "鼠鬚管"
    public var distributionVersion: String = ""
    public var rimeVersion: String = ""
    public var installationID: String = ""
    public var syncDir: String = ""
    public var isSquirrelInstalled: Bool = false
    public var squirrelAppPath: String = "/Library/Input Methods/Squirrel.app"
    public var userDirPath: String = ""

    public init() {}
}

public struct RimeBackupSnapshot: Identifiable, Equatable, Sendable {
    public var id: String { directoryURL.lastPathComponent }
    public var directoryURL: URL
    public var createdAt: Date
    public var reason: String
    public var files: [String]

    public init(directoryURL: URL, createdAt: Date, reason: String, files: [String]) {
        self.directoryURL = directoryURL
        self.createdAt = createdAt
        self.reason = reason
        self.files = files
    }
}
