import AppKit
import SwiftUI

// MARK: - General Settings

public struct GeneralSettingsView: View {
    @State private var settings = AppSettings.shared
    @State private var eventStore = EventKitStore.shared
    @State private var hotKeyManager = GlobalHotKeyManager.shared

    public init() {}

    public var body: some View {
        Form {
            Section {
                Toggle("开机自动启动", isOn: $settings.launchAtLogin)

                LabeledContent("显示 / 隐藏面板快捷键") {
                    HotKeyRecorderControl(hotKeyManager: hotKeyManager)
                }

                Toggle("关闭面板后自动释放视图以节省内存", isOn: $settings.releaseViewWhenClosed)
            }

            Section("日程与提醒事项") {
                Toggle("显示日程和提醒事项", isOn: $settings.showEvents)

                LabeledContent("日历访问权限") {
                    if eventStore.hasCalendarAccess {
                        Label("已授权", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(LunaTheme.safeGreen)
                    } else {
                        HStack(spacing: 6) {
                            Button("请求授权") {
                                Task { await eventStore.requestCalendarAccess() }
                            }
                            Button("系统设置") {
                                eventStore.openCalendarPrivacySettings()
                            }
                        }
                    }
                }

                LabeledContent("提醒事项访问权限") {
                    if eventStore.hasReminderAccess {
                        Label("已授权", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(LunaTheme.safeGreen)
                    } else {
                        HStack(spacing: 6) {
                            Button("请求授权") {
                                Task { await eventStore.requestReminderAccess() }
                            }
                            Button("系统设置") {
                                eventStore.openReminderPrivacySettings()
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 300)
        .onAppear {
            eventStore.refreshAuthorizationStatus()
        }
    }
}

// MARK: - Interactive Global HotKey Recorder

private struct HotKeyRecorderControl: View {
    let hotKeyManager: GlobalHotKeyManager
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button {
                toggleRecording()
            } label: {
                Text(buttonLabel)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .frame(minWidth: 110)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isRecording ? LunaTheme.safeGreen.opacity(0.18) : Color.primary.opacity(0.07))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(isRecording ? LunaTheme.safeGreen : Color.primary.opacity(0.14), lineWidth: 1)
                            )
                    )
            }
            .buttonStyle(.plain)

            if hotKeyManager.combo != nil {
                Button {
                    stopRecording()
                    hotKeyManager.setShortcut(nil)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("清除快捷键")
            }
        }
        .onDisappear { stopRecording() }
    }

    private var buttonLabel: String {
        if isRecording { return "请按下组合键…" }
        return hotKeyManager.combo?.displayString ?? "点击录制"
    }

    private func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            isRecording = true
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                if event.keyCode == 53 { // Escape cancels recording
                    stopRecording()
                    return nil
                }
                if let combo = HotKeyCombo.from(event: event) {
                    hotKeyManager.setShortcut(combo)
                    stopRecording()
                    return nil
                }
                NSSound.beep()
                return nil
            }
        }
    }

    private func stopRecording() {
        isRecording = false
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
    }
}

// MARK: - Appearance Settings

public struct AppearanceSettingsView: View {
    @State private var settings = AppSettings.shared
    private let previewDate = Date()

    public init() {}

    public var body: some View {
        Form {
            Section("面板外观") {
                Picker("主题", selection: $settings.theme) {
                    ForEach(ThemeType.allCases) { t in
                        Text(t.title).tag(t)
                    }
                }
                .pickerStyle(.segmented)

                Picker("背景色", selection: $settings.background) {
                    ForEach(BackgroundType.allCases) { bg in
                        Text(bg.title).tag(bg)
                    }
                }
                .pickerStyle(.segmented)

                LabeledContent("强调色") {
                    HStack(spacing: 6) {
                        ForEach(AccentColorType.allCases) { item in
                            Button {
                                settings.accentColor = item
                            } label: {
                                Circle()
                                    .fill(item.color)
                                    .frame(width: 16, height: 16)
                                    .overlay {
                                        if settings.accentColor == item {
                                            Circle()
                                                .strokeBorder(.white, lineWidth: 2)
                                                .padding(2)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Section("菜单栏显示") {
                Toggle("显示图标", isOn: $settings.showIcon)

                if settings.showIcon {
                    Picker("图标样式", selection: $settings.iconType) {
                        ForEach(MenuBarIconType.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Toggle("显示日期", isOn: $settings.showDate)

                if settings.showDate {
                    Picker("日期格式", selection: $settings.dateType) {
                        ForEach(MenuBarDateType.allCases) { fmt in
                            Text(fmt.format(previewDate)).tag(fmt)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 340)
    }
}

// MARK: - Calendar Settings

public struct CalendarSettingsView: View {
    @State private var settings = AppSettings.shared

    public init() {}

    public var body: some View {
        Form {
            Section("月历网格显示") {
                Toggle("显示农历", isOn: $settings.showLunar)
                Toggle("显示节假日", isOn: $settings.showHoliday)
                Toggle("显示放假 / 调休标记（休 / 班）", isOn: $settings.showHolidayMarker)
                Toggle("显示日程 / 提醒圆点标记", isOn: $settings.showEventMarker)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 220)
    }
}

// MARK: - About Settings

public struct AboutSettingsView: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var updater = AppDelegate.updater

    public init() {}

    private var versionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "4"
        return "v\(short) (\(build))"
    }

    public var body: some View {
        VStack(spacing: 12) {
            if let appIcon = NSApplication.shared.applicationIconImage {
                Image(nsImage: appIcon)
                    .resizable()
                    .frame(width: 68, height: 68)
            }

            VStack(spacing: 4) {
                Text("LunaCal")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .foregroundStyle(LunaTheme.textPrimary(scheme))

                Text(versionString)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(LunaTheme.textSecondary(scheme))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(LunaTheme.recessed(scheme)))
            }

            Text("超轻量原生 macOS 菜单栏农历、节假日与日程提醒工具。\n全异步按月批量缓存 + Apple Pro Dark 视觉设计。")
                .font(.system(size: 12))
                .foregroundStyle(LunaTheme.textSecondary(scheme))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            if let release = updater.status.availableRelease {
                Button {
                    updater.presentUpdateWindow()
                } label: {
                    Text("发现新版本 \(release.displayVersion) · 一键更新")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(LunaTheme.safeGreenFill))
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
                .padding(.top, 4)
            } else {
                Button {
                    updater.checkForUpdates(manual: true, openWindow: true)
                } label: {
                    Text(updater.status == .checking ? "正在检查更新…" : "检查更新")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LunaTheme.textPrimary(scheme))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(LunaTheme.recessed(scheme)))
                }
                .buttonStyle(LunaTactileButtonStyle(scale: 0.95))
                .disabled(updater.status.isBusy)
                .padding(.top, 4)
            }
        }
        .frame(width: 452, height: 280)
        .background(LunaTheme.canvas(scheme).ignoresSafeArea())
    }
}
