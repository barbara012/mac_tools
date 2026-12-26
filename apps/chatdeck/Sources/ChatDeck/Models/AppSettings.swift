import AppKit
import Foundation

enum SwitchShortcutModifier: String, Codable, CaseIterable, Identifiable {
    case option = "option"
    case control = "control"
    case command = "command"
    case disabled = "disabled"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .option: return "⌥ Option + 1~9（推荐）"
        case .control: return "⌃ Control + 1~9"
        case .command: return "⌘ Command + 1~9"
        case .disabled: return "关闭数字键切换"
        }
    }

    var symbol: String {
        switch self {
        case .option: return "⌥"
        case .control: return "⌃"
        case .command: return "⌘"
        case .disabled: return ""
        }
    }
}

enum GlobalToggleShortcut: String, Codable, CaseIterable, Identifiable {
    case controlOptionSpace = "ctrl_opt_space"
    case controlOptionC = "ctrl_opt_c"
    case optionBacktick = "opt_backtick"
    case disabled = "disabled"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .controlOptionSpace: return "⌃⌥ Space（默认）"
        case .controlOptionC: return "⌃⌥ C"
        case .optionBacktick: return "⌥ `（反引号）"
        case .disabled: return "关闭全局呼出快捷键"
        }
    }
}

struct CodableRect: Codable, Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(_ rect: CGRect) {
        self.x = Double(rect.origin.x)
        self.y = Double(rect.origin.y)
        self.width = Double(rect.size.width)
        self.height = Double(rect.size.height)
    }

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

struct AppSettings: Codable, Equatable {
    var autoLaunchOnSelect: Bool = true
    var hideInactiveManagedApps: Bool = true
    var syncCombinedDockBadge: Bool = true
    var showMenuBarIcon: Bool = true
    var switchModifier: SwitchShortcutModifier = .option
    var switchShortcutGlobal: Bool = false
    var globalToggleShortcut: GlobalToggleShortcut = .controlOptionSpace
    var sidebarWidth: Double = 72
    /// Persisted total unified frame (sidebar + content) in AppKit screen coordinates.
    var savedWorkspaceFrame: CodableRect? = nil
    var lastSelectedBundleID: String? = nil

    static let defaultWorkspaceSize = CGSize(width: 1120, height: 740)
    static let minimumContentWidth: CGFloat = 520
    static let minimumHeight: CGFloat = 460
}

@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    private let appsKey = "chatdeck.managedApps.v1"
    private let settingsKey = "chatdeck.settings.v1"

    @Published var apps: [ManagedApp] {
        didSet { saveApps() }
    }

    @Published var settings: AppSettings {
        didSet { saveSettings() }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: appsKey),
           let decoded = try? JSONDecoder().decode([ManagedApp].self, from: data),
           !decoded.isEmpty {
            self.apps = decoded
        } else {
            self.apps = ManagedApp.defaultPresets()
        }

        if let data = UserDefaults.standard.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = AppSettings()
        }
    }

    private func saveApps() {
        if let data = try? JSONEncoder().encode(apps) {
            UserDefaults.standard.set(data, forKey: appsKey)
        }
    }

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
    }

    func addApp(bundleIdentifier: String, displayName: String, appPath: String?) -> ManagedApp {
        if let existing = apps.first(where: { $0.bundleIdentifier == bundleIdentifier }) {
            return existing
        }
        let item = ManagedApp(bundleIdentifier: bundleIdentifier, displayName: displayName, appPath: appPath)
        apps.append(item)
        return item
    }

    func removeApp(_ app: ManagedApp) {
        apps.removeAll { $0.id == app.id }
    }

    func toggleDetached(_ app: ManagedApp) {
        guard let idx = apps.firstIndex(where: { $0.id == app.id }) else { return }
        apps[idx].isDetached.toggle()
    }

    func moveApp(from source: IndexSet, to destination: Int) {
        apps.move(fromOffsets: source, toOffset: destination)
    }

    func moveApp(id: UUID, toIndex targetIndex: Int) {
        guard let currentIndex = apps.firstIndex(where: { $0.id == id }),
              targetIndex >= 0, targetIndex < apps.count,
              currentIndex != targetIndex else { return }
        let item = apps.remove(at: currentIndex)
        apps.insert(item, at: targetIndex)
    }

    func resetDefaults() {
        apps = ManagedApp.defaultPresets()
    }
}
