import AppKit
import ServiceManagement
import SwiftUI

func localized(_ chinese: String, _ english: String) -> String {
    UserDefaults.standard.string(forKey: "language") == "en" ? english : chinese
}

extension AppDelegate {
    func updateLanguage() {
        status.button?.image = NSImage(
            systemSymbolName: "cat.fill",
            accessibilityDescription: localized("猫猫光标", "CatCursor")
        )
        status.button?.toolTip = nil
        settings?.title = localized("CatCursor 设置", "CatCursor Settings")
        menu()
    }

    func menu() {
        if menuOpen {
            menuNeedsRebuild = true
            return
        }
        let m = NSMenu()
        m.delegate = self
        func add(_ title: String, _ action: Selector, _ checked: Bool = false, key: String = "") {
            let item = m.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = self
            item.state = checked ? .on : .off
        }

        add(localized("设置…", "Settings…"), #selector(openSettings), key: ",")
        add(
            paused
                ? localized("恢复猫猫光标", "Resume CatCursor")
                : localized("暂停并恢复系统光标", "Pause and Restore System Pointer"),
            #selector(toggle)
        )
        if remote.active {
            m.addItem(
                withTitle: localized("远程输入 · 已保留系统指针", "Remote input · System pointer visible"),
                action: nil,
                keyEquivalent: ""
            )
        }
        m.addItem(.separator())
        add(localized("低占用模式（60 帧）", "Low Power Mode (60 FPS)"), #selector(togglePower), lowPower)
        add(localized("动物音效", "Animal Sounds"), #selector(toggleSounds), soundEnabled)
        add(
            localized("登录时启动", "Open at Login"),
            #selector(toggleLogin),
            SMAppService.mainApp.status == .enabled
        )
        m.addItem(.separator())
        for (index, animal) in Pet.all.enumerated() {
            add(animal.title, #selector(selectPet(_:)), animal.key == pet.key)
            m.items.last?.tag = index
        }
        m.addItem(.separator())
        if let available = Self.updater.status.availableRelease {
            add(
                localized("发现新版本 \(available.displayVersion)…", "Update Available \(available.displayVersion)…"),
                #selector(checkForUpdates)
            )
        } else {
            add(localized("检查更新…", "Check for Updates…"), #selector(checkForUpdates))
        }
        add(localized("退出 CatCursor", "Quit CatCursor"), #selector(quit), key: "q")
        status.menu = m
    }

    @objc func selectPet(_ sender: NSMenuItem) {
        defaults.set(Pet.all[sender.tag].key, forKey: "coat")
        sounds.stop()
        apply()
        refreshSettings()
    }

    @objc func togglePower() {
        defaults.set(!lowPower, forKey: "lowPower")
        apply()
        refreshSettings()
    }

    @objc func toggleSounds() {
        defaults.set(!soundEnabled, forKey: "sounds")
        apply()
        refreshSettings()
    }

    @objc func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
        } catch {
            NSAlert(error: error).runModal()
        }
        menu()
        refreshSettings()
    }

    @objc func openSettings() {
        if settings == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 696),
                styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(
                rootView: PreferencesView(
                    app: self,
                    updater: Self.updater,
                    state: settingsState
                )
            )
            window.center()
            settings = window
        }
        updateLanguage()
        refreshSettings()
        settings?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func refreshSettings() {
        settingsState.paused = paused
        settingsState.loginStatus = SMAppService.mainApp.status
        settingsState.remoteActive = remote.active
        settingsState.languageTick &+= 1
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if settings?.isVisible == true {
            refreshSettings()
            menu()
        }
    }
}

struct PreferencesView: View {
    @Environment(\.colorScheme) private var scheme

    let app: AppDelegate
    @ObservedObject var updater: MacToolsUpdater
    @ObservedObject var state: SettingsState

    @AppStorage("language") private var language = "zh-Hans"
    @AppStorage("coat") private var coat = "black"
    @AppStorage("scale") private var size = 0.78
    @AppStorage("opacity") private var opacity = 1.0
    @AppStorage("pointer") private var pointer = PointerMode.laser.rawValue
    @AppStorage("showIcon") private var showIcon = true
    @AppStorage("sounds") private var sounds = true
    @AppStorage("lowPower") private var lowPower = false

    private var paused: Bool { state.paused }
    private var login: SMAppService.Status { state.loginStatus }

    init(
        app: AppDelegate,
        updater: MacToolsUpdater,
        state: SettingsState
    ) {
        self.app = app
        self.updater = updater
        self.state = state
    }

    private let animalColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        ZStack {
            CatTheme.canvas(scheme).ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar
                    .padding(.horizontal, 18)
                    .padding(.top, 28)
                    .padding(.bottom, 10)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 10) {
                        appearanceCard
                        performanceCard
                        systemAndUpdateCard
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 12)
                }
                .scrollBounceBehavior(.basedOnSize)

                footerBar
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(CatTheme.card(scheme))
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(CatTheme.hairline(scheme))
                            .frame(height: 0.5)
                    }
            }
        }
        .frame(width: 520, height: 696)
        .onChange(of: language) { app.updateLanguage(); app.refreshSettings() }
        .onChange(of: coat) { app.sounds.stop(); app.apply() }
        .onChange(of: size) { app.apply() }
        .onChange(of: opacity) { app.apply() }
        .onChange(of: pointer) { app.apply() }
        .onChange(of: showIcon) { app.apply() }
        .onChange(of: sounds) { app.apply() }
        .onChange(of: lowPower) { app.apply() }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        paused
                            ? CatTheme.amberText(scheme).opacity(0.15)
                            : CatTheme.greenText(scheme).opacity(0.14)
                    )
                    .frame(width: 40, height: 40)
                Image(systemName: "cat.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(paused ? CatTheme.amberText(scheme) : CatTheme.greenText(scheme))
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(localized("CatCursor 猫猫光标", "CatCursor"))
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(CatTheme.textPrimary(scheme))
                    statusPill
                    if state.remoteActive {
                        Text(localized("远程兼容", "Remote"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(CatTheme.amberText(scheme))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(CatTheme.amberText(scheme).opacity(0.13)))
                    }
                }
                Text(localized("原生 CoreGraphics 渲染 · 支持 120Hz 与睡眠降帧", "Native CoreGraphics · 120Hz & 10 FPS sleep throttling"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(CatTheme.textSecondary(scheme))
            }

            Spacer(minLength: 8)

            Button {
                app.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 10.5, weight: .bold))
                    Text(paused ? localized("恢复", "Resume") : localized("暂停", "Pause"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(paused ? Color.white : CatTheme.textPrimary(scheme))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(paused ? CatTheme.ctaGreenFill : CatTheme.recessed(scheme))
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var statusPill: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(paused ? CatTheme.amberText(scheme) : CatTheme.greenText(scheme))
                .frame(width: 6, height: 6)
            Text(paused ? localized("已暂停", "Paused") : localized("运行中", "Active"))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(paused ? CatTheme.amberText(scheme) : CatTheme.greenText(scheme))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(
            Capsule().fill(
                (paused ? CatTheme.amberText(scheme) : CatTheme.greenText(scheme)).opacity(0.13)
            )
        )
    }

    private var appearanceCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            sectionTitle(localized("外观与宠物", "Pet & Appearance"))

            LazyVGrid(columns: animalColumns, spacing: 7) {
                ForEach(Pet.all) { item in
                    let selected = coat == item.key
                    Button {
                        coat = item.key
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(item.swatchColor)
                                .frame(width: 10, height: 10)
                                .overlay(
                                    Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.7)
                                )
                            Text(item.title)
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(
                                    selected ? CatTheme.greenText(scheme) : CatTheme.textPrimary(scheme)
                                )
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(
                                    selected
                                        ? CatTheme.greenText(scheme).opacity(scheme == .dark ? 0.16 : 0.12)
                                        : CatTheme.recessed(scheme)
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(
                                    selected ? CatTheme.greenText(scheme).opacity(0.45) : Color.clear,
                                    lineWidth: 0.8
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack {
                Text(localized("体型大小", "Size"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(CatTheme.textPrimary(scheme))
                Spacer()
                segmentedControl(
                    options: [
                        (0.55, localized("小", "Small")),
                        (0.78, localized("中", "Medium")),
                        (1.16, localized("大", "Large"))
                    ],
                    selected: size,
                    onSelect: { size = $0 }
                )
            }

            HStack(spacing: 12) {
                Text(localized("动物不透明度", "Opacity"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(CatTheme.textPrimary(scheme))
                Spacer()
                Slider(value: $opacity, in: 0.1...1.0)
                    .tint(CatTheme.ctaGreenFill)
                    .frame(width: 170)
                Text(opacity, format: .percent.precision(.fractionLength(0)))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(CatTheme.textSecondary(scheme))
                    .frame(width: 42, alignment: .trailing)
            }

            HStack {
                Text(localized("指针模式", "Pointer"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(CatTheme.textPrimary(scheme))
                Spacer()
                segmentedControl(
                    options: PointerMode.allCases.map { ($0.rawValue, $0.title) },
                    selected: pointer,
                    onSelect: { pointer = $0 }
                )
            }
        }
        .padding(13)
        .catCard()
    }

    private var performanceCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionTitle(localized("互动与性能", "Interaction & Performance"))

            toggleRow(
                title: localized("动物音效", "Animal Sounds"),
                subtitle: localized("调音量与轻摇转圈时播放本地音效，无需麦克风权限", "Plays local sound cues on volume change & spin (no mic permission)"),
                isOn: $sounds
            )

            toggleRow(
                title: localized("低占用模式（60 帧）", "Low Power Mode (60 FPS)"),
                subtitle: localized("休眠后两种模式均自动降至 10 帧，移动鼠标立即恢复", "Drops to 10 FPS during sleep; wakes immediately on mouse move"),
                isOn: $lowPower
            )
        }
        .padding(13)
        .catCard()
    }

    private var systemAndUpdateCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionTitle(localized("系统与更新", "System & Updates"))

            HStack {
                Text(localized("界面语言", "Language"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(CatTheme.textPrimary(scheme))
                Spacer()
                segmentedControl(
                    options: [("zh-Hans", "简体中文"), ("en", "English")],
                    selected: language,
                    onSelect: { language = $0 }
                )
            }

            if login == .requiresApproval {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(localized("登录时启动", "Open at Login"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(CatTheme.textPrimary(scheme))
                        Text(localized("需在系统设置中批准登录项", "Approval required in System Settings"))
                            .font(.system(size: 11))
                            .foregroundStyle(CatTheme.amberText(scheme))
                    }
                    Spacer()
                    Button(localized("前往批准…", "Open Settings…")) {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(CatTheme.amberText(scheme))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(CatTheme.amberText(scheme).opacity(0.14)))
                }
            } else {
                toggleRow(
                    title: localized("登录时启动", "Open at Login"),
                    subtitle: localized("随 macOS 登录自动启动并驻留菜单栏", "Automatically launch at macOS login"),
                    isOn: Binding(get: { login == .enabled }, set: { _ in app.toggleLogin() })
                )
            }

            toggleRow(
                title: localized("在菜单栏显示猫咪图标", "Show Cat Icon in Menu Bar"),
                subtitle: localized("隐藏图标后，再次打开 CatCursor 即可返回设置", "Reopen CatCursor anytime to restore the menu bar icon"),
                isOn: $showIcon
            )

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("CatCursor \(updater.currentDisplayVersion)")
                            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(CatTheme.textPrimary(scheme))
                        if let rel = updater.status.availableRelease {
                            Text(localized("有新版本 \(rel.displayVersion)", "New \(rel.displayVersion)"))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(CatTheme.greenText(scheme))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(CatTheme.greenText(scheme).opacity(0.14)))
                        }
                    }
                    Text(localized("支持应用内一键下载、SHA-256 校验与本机签名保留", "In-app 1-click update with SHA-256 verification & local re-signing"))
                        .font(.system(size: 11))
                        .foregroundStyle(CatTheme.textSecondary(scheme))
                }
                Spacer()
                Button {
                    app.checkForUpdates()
                } label: {
                    Text(
                        updater.status.availableRelease != nil
                            ? localized("立即更新", "Update Now")
                            : localized("检查更新", "Check Updates")
                    )
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(
                        updater.status.availableRelease != nil ? Color.white : CatTheme.textPrimary(scheme)
                    )
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule().fill(
                            updater.status.availableRelease != nil
                                ? CatTheme.ctaGreenFill
                                : CatTheme.recessed(scheme)
                        )
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 2)
        }
        .padding(13)
        .catCard()
    }

    private var footerBar: some View {
        HStack {
            Text(localized("致谢 SpaceX-Vision/CatCursor & @bitan_builds · MIT", "Credits: SpaceX-Vision/CatCursor & @bitan_builds · MIT"))
                .font(.system(size: 11))
                .foregroundStyle(CatTheme.textTertiary(scheme))
            Spacer()
            Button {
                app.quit()
            } label: {
                Text(localized("退出应用", "Quit"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(CatTheme.redText(scheme))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(CatTheme.redText(scheme).opacity(0.12)))
            }
            .buttonStyle(.plain)
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(CatTheme.textSecondary(scheme))
    }

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(CatTheme.textPrimary(scheme))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(CatTheme.textSecondary(scheme))
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(CatTheme.ctaGreenFill)
                .controlSize(.small)
        }
    }

    private func segmentedControl<T: Equatable>(
        options: [(T, String)],
        selected: T,
        onSelect: @escaping (T) -> Void
    ) -> some View {
        HStack(spacing: 3) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let isSelected = option.0 == selected
                Button {
                    onSelect(option.0)
                } label: {
                    Text(option.1)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(
                            isSelected ? CatTheme.textPrimary(scheme) : CatTheme.textSecondary(scheme)
                        )
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? CatTheme.pillActive(scheme) : Color.clear)
                                .shadow(
                                    color: (isSelected && scheme == .light)
                                        ? Color.black.opacity(0.06) : Color.clear,
                                    radius: 2, x: 0, y: 1
                                )
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(CatTheme.recessed(scheme))
        )
    }
}
