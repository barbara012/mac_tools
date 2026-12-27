import AppKit
import Observation
import ServiceManagement
import SwiftUI

public enum ThemeType: Int, CaseIterable, Identifiable {
    case auto = 0
    case light = 1
    case dark = 2

    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .auto: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "Pro Dark"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .auto: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public var nsAppearance: NSAppearance? {
        switch self {
        case .auto: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

public enum BackgroundType: Int, CaseIterable, Identifiable {
    case translucent = 0
    case solid = 1

    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .translucent: return "半透明"
        case .solid: return "实色炭黑"
        }
    }
}

public enum AccentColorType: Int, CaseIterable, Identifiable {
    case red = 0, orange, yellow, green, mint, cyan, blue, purple, indigo, pink, brown, gray

    public var id: Int { rawValue }

    public var color: Color {
        switch self {
        case .red: return Color(red: 0.920, green: 0.270, blue: 0.240)
        case .orange: return Color(red: 0.996, green: 0.608, blue: 0.165)
        case .yellow: return Color(red: 0.965, green: 0.776, blue: 0.200)
        case .green: return Color(red: 0.188, green: 0.820, blue: 0.345)
        case .mint: return Color(red: 0.200, green: 0.780, blue: 0.680)
        case .cyan: return Color(red: 0.240, green: 0.720, blue: 0.880)
        case .blue: return Color(red: 0.231, green: 0.510, blue: 0.965)
        case .purple: return Color(red: 0.640, green: 0.440, blue: 0.940)
        case .indigo: return Color(red: 0.400, green: 0.450, blue: 0.920)
        case .pink: return Color(red: 0.930, green: 0.360, blue: 0.560)
        case .brown: return Color(red: 0.740, green: 0.560, blue: 0.380)
        case .gray: return Color(red: 0.596, green: 0.596, blue: 0.616)
        }
    }

    /// Richer CTA/today tile fill tuned for crisp white foreground legibility.
    public var fillColor: Color {
        switch self {
        case .green: return Color(red: 0.157, green: 0.718, blue: 0.318)
        case .orange: return Color(red: 0.880, green: 0.510, blue: 0.110)
        case .yellow: return Color(red: 0.800, green: 0.610, blue: 0.120)
        case .blue: return Color(red: 0.180, green: 0.440, blue: 0.880)
        default: return color
        }
    }
}

public enum MenuBarIconType: Int, CaseIterable, Identifiable {
    case appIcon = 0
    case rectangle = 1
    case rectangleFill = 2
    case calendar = 3

    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .appIcon: return "月兔"
        case .rectangle: return "方框日期"
        case .rectangleFill: return "实心日期"
        case .calendar: return "日历图标"
        }
    }
}

public enum MenuBarDateType: Int, CaseIterable, Identifiable {
    case md = 0
    case mde = 1
    case md2 = 2
    case mde2 = 3
    case ymd = 4
    case ymde = 5
    case ymd2 = 6
    case ymde2 = 7

    public var id: Int { rawValue }

    private static let formatters: [MenuBarDateType: DateFormatter] = {
        let templates: [MenuBarDateType: String] = [
            .md: "M/d",
            .mde: "M/d EEE",
            .md2: "MM/dd",
            .mde2: "MM/dd EEE",
            .ymd: "yyyy/M/d",
            .ymde: "yyyy/M/d EEE",
            .ymd2: "yyyy/MM/dd",
            .ymde2: "yyyy/MM/dd EEE"
        ]
        var dict: [MenuBarDateType: DateFormatter] = [:]
        for (k, fmt) in templates {
            let df = DateFormatter()
            df.locale = Locale.autoupdatingCurrent
            df.dateFormat = fmt
            dict[k] = df
        }
        return dict
    }()

    public func format(_ date: Date) -> String {
        Self.formatters[self]?.string(from: date) ?? ""
    }
}

public extension Notification.Name {
    static let lunaMenuBarConfigChanged = Notification.Name("LunaCal.menuBarConfigChanged")
    static let lunaPinPopoverChanged = Notification.Name("LunaCal.pinPopoverChanged")
    static let lunaGlobalShortcutChanged = Notification.Name("LunaCal.globalShortcutChanged")
}

/// Centralized, fine-grained observable app preferences backed by UserDefaults.
@MainActor
@Observable
public final class AppSettings {
    public static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    public var theme: ThemeType {
        didSet {
            defaults.set(theme.rawValue, forKey: Keys.theme)
            NotificationCenter.default.post(name: .lunaMenuBarConfigChanged, object: nil)
        }
    }
    public var background: BackgroundType {
        didSet {
            defaults.set(background.rawValue, forKey: Keys.background)
            NotificationCenter.default.post(name: .lunaMenuBarConfigChanged, object: nil)
        }
    }
    public var accentColor: AccentColorType {
        didSet { defaults.set(accentColor.rawValue, forKey: Keys.accentColor) }
    }
    public var showIcon: Bool {
        didSet {
            defaults.set(showIcon, forKey: Keys.showIcon)
            NotificationCenter.default.post(name: .lunaMenuBarConfigChanged, object: nil)
        }
    }
    public var iconType: MenuBarIconType {
        didSet {
            defaults.set(iconType.rawValue, forKey: Keys.iconType)
            NotificationCenter.default.post(name: .lunaMenuBarConfigChanged, object: nil)
        }
    }
    public var showDate: Bool {
        didSet {
            defaults.set(showDate, forKey: Keys.showDate)
            NotificationCenter.default.post(name: .lunaMenuBarConfigChanged, object: nil)
        }
    }
    public var dateType: MenuBarDateType {
        didSet {
            defaults.set(dateType.rawValue, forKey: Keys.dateType)
            NotificationCenter.default.post(name: .lunaMenuBarConfigChanged, object: nil)
        }
    }
    public var showLunar: Bool {
        didSet { defaults.set(showLunar, forKey: Keys.showLunar) }
    }
    public var showHoliday: Bool {
        didSet { defaults.set(showHoliday, forKey: Keys.showHoliday) }
    }
    public var showHolidayMarker: Bool {
        didSet { defaults.set(showHolidayMarker, forKey: Keys.showHolidayMarker) }
    }
    public var showEventMarker: Bool {
        didSet { defaults.set(showEventMarker, forKey: Keys.showEventMarker) }
    }
    public var showEvents: Bool {
        didSet { defaults.set(showEvents, forKey: Keys.showEvents) }
    }
    public var releaseViewWhenClosed: Bool {
        didSet { defaults.set(releaseViewWhenClosed, forKey: Keys.releaseViewWhenClosed) }
    }
    public var launchAtLogin: Bool {
        didSet { applyLaunchAtLogin(launchAtLogin) }
    }

    private enum Keys {
        static let theme = "LunaCal.theme"
        static let background = "LunaCal.background"
        static let accentColor = "LunaCal.accentColor"
        static let showIcon = "LunaCal.showIcon"
        static let iconType = "LunaCal.iconType"
        static let showDate = "LunaCal.showDate"
        static let dateType = "LunaCal.dateType"
        static let showLunar = "LunaCal.showLunar"
        static let showHoliday = "LunaCal.showHoliday"
        static let showHolidayMarker = "LunaCal.showHolidayMarker"
        static let showEventMarker = "LunaCal.showEventMarker"
        static let showEvents = "LunaCal.showEvents"
        static let releaseViewWhenClosed = "LunaCal.releaseViewWhenClosed"
        static let proDarkMigrationV1 = "LunaCal.proDarkMigrationV1"
    }

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            Keys.theme: ThemeType.dark.rawValue,
            Keys.background: BackgroundType.solid.rawValue,
            Keys.accentColor: AccentColorType.green.rawValue,
            Keys.showIcon: true,
            Keys.iconType: MenuBarIconType.rectangle.rawValue,
            Keys.showDate: true,
            Keys.dateType: MenuBarDateType.mde.rawValue,
            Keys.showLunar: true,
            Keys.showHoliday: true,
            Keys.showHolidayMarker: true,
            Keys.showEventMarker: true,
            Keys.showEvents: true,
            Keys.releaseViewWhenClosed: true
        ])

        // One-time upgrade from legacy light-vibrancy blue defaults to sculpted Apple Pro Dark
        if !d.bool(forKey: Keys.proDarkMigrationV1) {
            if d.object(forKey: Keys.theme) != nil, d.integer(forKey: Keys.theme) == ThemeType.auto.rawValue {
                d.set(ThemeType.dark.rawValue, forKey: Keys.theme)
            }
            if d.object(forKey: Keys.background) != nil, d.integer(forKey: Keys.background) == BackgroundType.translucent.rawValue {
                d.set(BackgroundType.solid.rawValue, forKey: Keys.background)
            }
            if d.object(forKey: Keys.accentColor) != nil, d.integer(forKey: Keys.accentColor) == AccentColorType.blue.rawValue {
                d.set(AccentColorType.green.rawValue, forKey: Keys.accentColor)
            }
            d.set(true, forKey: Keys.proDarkMigrationV1)
        }

        self.theme = ThemeType(rawValue: d.integer(forKey: Keys.theme)) ?? .dark
        self.background = BackgroundType(rawValue: d.integer(forKey: Keys.background)) ?? .solid
        self.accentColor = AccentColorType(rawValue: d.integer(forKey: Keys.accentColor)) ?? .green
        self.showIcon = d.bool(forKey: Keys.showIcon)
        self.iconType = MenuBarIconType(rawValue: d.integer(forKey: Keys.iconType)) ?? .rectangle
        self.showDate = d.bool(forKey: Keys.showDate)
        self.dateType = MenuBarDateType(rawValue: d.integer(forKey: Keys.dateType)) ?? .mde
        self.showLunar = d.bool(forKey: Keys.showLunar)
        self.showHoliday = d.bool(forKey: Keys.showHoliday)
        self.showHolidayMarker = d.bool(forKey: Keys.showHolidayMarker)
        self.showEventMarker = d.bool(forKey: Keys.showEventMarker)
        self.showEvents = d.bool(forKey: Keys.showEvents)
        self.releaseViewWhenClosed = d.bool(forKey: Keys.releaseViewWhenClosed)
        self.launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func applyLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
        } catch {
            // Non-fatal when running outside /Applications during dev
        }
    }
}
