import AppKit
import Darwin
import Foundation
import IcedAmericanoCore
import Observation
import ServiceManagement

@MainActor
@Observable
final class AppState {
    let store: ProfileStore
    let proxyManager: SystemProxyManager
    let helperClient = HelperClient()
    let api = CoreApiClient()
    let networkMonitor = NetworkMonitor()
    let updater = MacToolsUpdater(appID: "iced-americano", appDisplayName: "冰美式")

    var settings: AppSettings
    var localOverrides: LocalOverrideConfig
    var profiles: [ConfigProfile]
    var parsedActiveConfig: ParsedConfig

    var runState: ProxyRunState = .stopped
    var statusError: String?
    var connectedSince: Date?
    var coreVersion: String = "v1.19"
    var helperStatus: HelperStatus = HelperStatus()
    var helperNeedsUpdate: Bool = false
    var isUpgradingHelper: Bool = false
    var activeProxyInterfaces: [String] = []
    var activeMixedPort: Int = 6152
    var localLanIP: String?

    var effectiveMixedPort: Int {
        isRunning ? activeMixedPort : settings.mixedPort
    }

    var proxyGroups: [ProxyGroupUI] = []
    var proxyNodes: [String: ProxyNodeUI] = [:]

    var currentTraffic: TrafficSample = TrafficSample()
    var trafficHistory: [TrafficSample] = []
    var totalUploadBytes: Int64 = 0
    var totalDownloadBytes: Int64 = 0

    var activeConnections: [ActiveConnection] = []
    var recentClosedConnections: [ActiveConnection] = []
    var logs: [CoreLogEntry] = []

    var diagnostics: DiagnosticResult = DiagnosticResult()
    var toastMessage: String?
    var isBusy: Bool = false

    // Event-driven stream gating -> 0.0% idle CPU when UI closed & menu speed hidden!
    var isDashboardVisible: Bool = false {
        didSet { updateTelemetryStreams() }
    }
    var isDashboardFocused: Bool = false
    var isActivityTabActive: Bool = false {
        didSet { updateTelemetryStreams() }
    }
    var isMenuPopoverOpen: Bool = false {
        didSet { updateTelemetryStreams() }
    }

    private var userCoreProcess: Process?
    private var runningViaHelper: Bool = false
    private var controllerPort: Int = 19090
    private var controllerSecret: String = ""
    private var activeDnsPort: Int = 1053
    private var lifecycleGeneration: UInt64 = 0
    private var didEmergencyShutdown: Bool = false
    private var isTestingAllGroups: Bool = false
    private var appNapActivity: NSObjectProtocol?
    private var recentCrashDates: [Date] = []

    private var trafficTask: Task<Void, Never>?
    private var connectionsTask: Task<Void, Never>?
    private var logsTask: Task<Void, Never>?
    private var helperWatchdogTask: Task<Void, Never>?
    private var subscriptionAutoUpdateTask: Task<Void, Never>?
    private var proxyApplyTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var logSequence: Int64 = 0
    private var lastKnownActiveMap: [String: ActiveConnection] = [:]
    private var selectedPolicies: [String: String] = [:]

    var activeProfile: ConfigProfile {
        profiles.first(where: { $0.id == settings.activeProfileId }) ?? profiles[0]
    }

    var isRunning: Bool { runState == .running }

    init() {
        let store = ProfileStore()
        self.store = store
        self.proxyManager = SystemProxyManager(supportDir: store.supportDir)

        let loadedSettings = store.loadSettings()
        let loadedOverrides = store.loadLocalOverrides()
        let loadedProfiles = store.loadProfiles()
        self.settings = loadedSettings
        self.localOverrides = loadedOverrides
        self.profiles = loadedProfiles
        let active = loadedProfiles.first(where: { $0.id == loadedSettings.activeProfileId }) ?? loadedProfiles[0]
        self.parsedActiveConfig = ConfigParser.parse(active.rawContent)
        self.selectedPolicies = store.loadSelectedPolicies(for: active.id)
        self.localLanIP = SystemProxyManager.localLANIPAddress()

        // Offload geo-asset copy and orphaned-proxy recovery off MainActor so launch window paints immediately!
        let bundleRes = Bundle.main.resourceURL
        Task.detached(priority: .utility) { [store, proxyManager] in
            store.ensureGeoAssets(bundleResourceURL: bundleRes)
            proxyManager.recoverIfNeeded()
        }

        // Sync Launch-at-Login state
        if #available(macOS 13.0, *) {
            settings.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }

        seedStaticGroupsFromConfig()
        refreshHelperStatus()
        detectCoreVersion()

        networkMonitor.start { [weak self] in
            Task { @MainActor [weak self] in
                await self?.handlePhysicalNetworkChange()
            }
        }
        startSubscriptionAutoUpdateLoop()
        updater.beforeTerminate = { [weak self] in
            self?.synchronousEmergencyShutdown()
        }
        updater.scheduleAutomaticCheck()
    }

    func seedStaticGroupsFromConfig() {
        let parsed = parsedActiveConfig
        if !isRunning {
            let saved = selectedPolicies
            let staticGroups = parsed.proxyGroups.filter { !$0.hidden }.map { g in
                let persisted = saved[g.name]
                let validSaved: String? = {
                    guard let choice = persisted, !choice.isEmpty else { return nil }
                    if g.proxies.contains(choice) || g.policyPath != nil { return choice }
                    return nil
                }()
                let now = validSaved ?? g.proxies.first ?? "DIRECT"
                return ProxyGroupUI(name: g.name, type: g.type, now: now, all: g.proxies, hidden: g.hidden)
            }
            proxyGroups = staticGroups
            var nodeMap: [String: ProxyNodeUI] = [:]
            for p in parsed.proxies {
                nodeMap[p.name] = ProxyNodeUI(name: p.name, type: p.type)
            }
            for g in parsed.proxyGroups {
                nodeMap[g.name] = ProxyNodeUI(name: g.name, type: g.type)
            }
            nodeMap["DIRECT"] = ProxyNodeUI(name: "DIRECT", type: "Direct")
            nodeMap["REJECT"] = ProxyNodeUI(name: "REJECT", type: "Reject")
            proxyNodes = nodeMap
        }
    }

    func refreshHelperStatus() {
        let coreBin = locateBundledBinary("iced-americano-core")
        let helperBin = locateBundledBinary("iced-americano-helper")
        Task.detached(priority: .utility) { [helperClient] in
            let st = helperClient.queryStatus()
            let needsUpgrade: Bool
            if st.installed, let coreBin, let helperBin {
                needsUpgrade = helperClient.needsBinaryUpgrade(bundledCoreURL: coreBin, bundledHelperURL: helperBin)
            } else {
                needsUpgrade = false
            }
            await MainActor.run { [weak self] in
                self?.helperStatus = st
                self?.helperNeedsUpdate = needsUpgrade
            }
        }
    }

    private func mergedBypassDomains() -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for d in (parsedActiveConfig.general.skipProxy + localOverrides.extraSkipProxy) {
            let clean = d.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty && seen.insert(clean.lowercased()).inserted {
                out.append(clean)
            }
        }
        return out
    }

    private func makeRuntimeConfigOptions(mixedPort: Int, dnsPort: Int) -> MacRuntimeConfigOptions {
        MacRuntimeConfigOptions(
            outboundMode: settings.outboundMode,
            enhancedMode: settings.enhancedModeEnabled,
            mixedPort: mixedPort,
            allowLan: settings.allowLan,
            ipv6Enabled: settings.ipv6Enabled,
            fakeIpEnabled: settings.fakeIpEnabled,
            dnsPort: dnsPort,
            processMatchEnabled: settings.processMatchEnabled,
            tunStrictRoute: settings.tunStrictRoute,
            overrides: localOverrides
        )
    }

    private func detectCoreVersion() {
        guard let bin = locateBundledBinary("iced-americano-core") else { return }
        Task.detached(priority: .utility) {
            let proc = Process()
            proc.executableURL = bin
            proc.arguments = ["-version"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = FileHandle.nullDevice
            if (try? proc.run()) != nil {
                // Read stdout to EOF BEFORE waitUntilExit to prevent 64KB pipe deadlock
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                if let s = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                    await MainActor.run { [weak self] in
                        self?.coreVersion = s
                    }
                }
            }
        }
    }

    func locateBundledBinary(_ name: String) -> URL? {
        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            let candidate = execDir.appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        // Fallback during `swift run` development
        let devCandidate = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("build/\(name)")
        if FileManager.default.isExecutableFile(atPath: devCandidate.path) {
            return devCandidate
        }
        return nil
    }

    // MARK: - Core Lifecycle

    func toggleStartStop() {
        Task {
            if runState == .running || runState == .starting {
                await stopCore()
            } else {
                await startCore()
            }
        }
    }

    func startCore() async {
        guard runState != .starting else { return }
        lifecycleGeneration &+= 1
        let gen = lifecycleGeneration
        proxyApplyTask?.cancel()
        proxyApplyTask = nil
        runState = .starting
        statusError = nil

        if settings.enhancedModeEnabled {
            let st = await Task.detached { [helperClient] in helperClient.queryStatus() }.value
            helperStatus = st
            if !st.installed {
                do {
                    try await installEnhancedHelper()
                } catch {
                    statusError = "增强模式未授权：\(error.localizedDescription)"
                    runState = .stopped
                    showToast(statusError!)
                    return
                }
            }
        }

        // Stop any existing core FIRST so our own old ports are freed before probing!
        await stopProcessOnly()
        guard lifecycleGeneration == gen else { return }

        let preferredMixed = settings.mixedPort
        let boundMixedPort = Self.findAvailableLoopbackPort(preferred: preferredMixed)
        let ctlPort = Self.findAvailableLoopbackPort(preferred: 19090, avoiding: boundMixedPort)
        let dnsPort = Self.findAvailableUdpAndTcpPort(preferred: 1053, avoiding: [boundMixedPort, ctlPort])
        let secret = HelperClient.randomHexToken(byteCount: 16)
        activeMixedPort = boundMixedPort
        activeDnsPort = dnsPort
        controllerPort = ctlPort
        controllerSecret = secret
        api.configure(hostPort: "127.0.0.1:\(ctlPort)", secret: secret)

        let options = makeRuntimeConfigOptions(mixedPort: boundMixedPort, dnsPort: dnsPort)
        let yaml = ConfigParser.toMihomoYaml(activeProfile.rawContent, options: options)
        let configURL: URL
        do {
            configURL = try store.writeRuntimeYaml(yaml)
        } catch {
            statusError = "写入运行配置失败：\(error.localizedDescription)"
            runState = .error
            showToast(statusError!)
            return
        }

        if settings.enhancedModeEnabled {
            do {
                let myPid = Int(getpid())
                let st = try await Task.detached { [helperClient, home = store.coreHomeDir.path, cfg = configURL.path, ext = "127.0.0.1:\(ctlPort)", sec = secret] in
                    try helperClient.startCore(homeDir: home, configPath: cfg, extCtl: ext, secret: sec, parentPid: myPid)
                }.value
                guard lifecycleGeneration == gen else { return }
                helperStatus = st
                runningViaHelper = true
            } catch {
                statusError = "增强模式启动失败：\(error.localizedDescription)"
                runState = .error
                showToast(statusError!)
                return
            }
        } else {
            guard let bin = locateBundledBinary("iced-americano-core") else {
                statusError = "未找到内置核心程序"
                runState = .error
                showToast(statusError!)
                return
            }
            do {
                try await launchUserCore(binary: bin, configURL: configURL, ctlPort: ctlPort, secret: secret)
                guard lifecycleGeneration == gen else { return }
                runningViaHelper = false
            } catch {
                statusError = "启动失败：\(error.localizedDescription)"
                runState = .error
                showToast(statusError!)
                return
            }
        }

        // Flip UI to running IMMEDIATELY (~128ms!) while System Proxy & live proxy list apply concurrently!
        connectedSince = Date()
        totalUploadBytes = 0
        totalDownloadBytes = 0
        trafficHistory = []
        activeConnections = []
        recentClosedConnections = []
        lastKnownActiveMap = [:]
        runState = .running
        localLanIP = SystemProxyManager.localLANIPAddress()
        beginAppNapAssertion()
        startHelperWatchdogIfNeeded(generation: gen)
        updateTelemetryStreams()

        if boundMixedPort != preferredMixed {
            showToast("端口 \(preferredMixed) 被占用，已自动使用 :\(boundMixedPort) 启动")
        } else {
            showToast(settings.enhancedModeEnabled ? "冰美式已启动（增强模式 TUN）" : "冰美式已启动")
        }

        if settings.systemProxyEnabled {
            let bypass = mergedBypassDomains()
            let port = boundMixedPort
            proxyApplyTask = Task {
                let ifaces = await Task.detached { [proxyManager] in
                    proxyManager.enableSystemProxy(port: port, bypassDomains: bypass)
                }.value
                guard !Task.isCancelled, self.lifecycleGeneration == gen, self.isRunning else {
                    // User stopped while proxy enablement was in flight: immediately restore!
                    await Task.detached { [proxyManager] in proxyManager.disableSystemProxy() }.value
                    return
                }
                self.activeProxyInterfaces = ifaces
            }
        } else {
            activeProxyInterfaces = []
        }

        Task {
            guard self.lifecycleGeneration == gen, self.isRunning else { return }
            if let ver = await api.fetchVersion() {
                self.coreVersion = ver
            }
            await self.syncAndRestorePoliciesWithCore()
        }
    }

    private func launchUserCore(binary: URL, configURL: URL, ctlPort: Int, secret: String) async throws {
        let proc = Process()
        proc.executableURL = binary
        proc.arguments = [
            "-d", store.coreHomeDir.path,
            "-f", configURL.path,
            "-ext-ctl", "127.0.0.1:\(ctlPort)",
            "-secret", secret,
            "-parent-pid", "\(getpid())"
        ]

        // Non-blocking stdout monitor: resolves the EXACT millisecond "READY " arrives (~128ms!),
        // then continuously discards remaining stdout bytes so the 64KB pipe can NEVER block!
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        final class BoundedBuffer: @unchecked Sendable {
            private let lock = NSLock()
            private var data = Data()
            func append(_ chunk: Data) {
                lock.lock()
                if data.count < 8192 { data.append(chunk.prefix(8192 - data.count)) }
                lock.unlock()
            }
            func string() -> String {
                lock.lock()
                defer { lock.unlock() }
                return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
        }
        final class ReadyGate: @unchecked Sendable {
            private let lock = NSLock()
            private var ready = false
            private var lineCarry = ""
            func feed(_ chunk: Data) {
                lock.lock()
                defer { lock.unlock() }
                if ready { return }
                if let str = String(data: chunk, encoding: .utf8) {
                    lineCarry += str
                    if lineCarry.contains("READY ") {
                        ready = true
                        lineCarry = ""
                    } else if lineCarry.count > 4096 {
                        lineCarry = String(lineCarry.suffix(512))
                    }
                }
            }
            func isReady() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                return ready
            }
        }

        let errBuf = BoundedBuffer()
        let readyGate = ReadyGate()

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            readyGate.feed(chunk)
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            errBuf.append(chunk)
        }

        try proc.run()
        // Immediately close parent's write ends of stdout/stderr pipes so EOF is delivered deterministically & zero FDs leak!
        try? outPipe.fileHandleForWriting.close()
        try? errPipe.fileHandleForWriting.close()
        userCoreProcess = proc

        // Fast 10ms check on stdout READY signal (typical ~25-128ms; generous 18s ceiling for first-run ruleset downloads)
        let start = ContinuousClock.now
        while start.duration(to: .now) < .seconds(18) {
            if readyGate.isReady() {
                proc.terminationHandler = { [weak self] terminated in
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    try? outPipe.fileHandleForReading.close()
                    try? errPipe.fileHandleForReading.close()
                    Task { @MainActor [weak self] in
                        guard let self, self.userCoreProcess === terminated, self.runState == .running else { return }
                        self.userCoreProcess = nil
                        await self.handleUnexpectedCoreExit()
                    }
                }
                return
            }
            if !proc.isRunning {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                try? outPipe.fileHandleForReading.close()
                try? errPipe.fileHandleForReading.close()
                let msg = errBuf.string()
                throw NSError(domain: "CoreLaunch", code: Int(proc.terminationStatus), userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "进程异常退出" : msg])
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil
        try? outPipe.fileHandleForReading.close()
        try? errPipe.fileHandleForReading.close()
        proc.terminate()
        let deadline = Date().addingTimeInterval(1.5)
        while proc.isRunning && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        if proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
        userCoreProcess = nil
        throw NSError(domain: "CoreLaunch", code: -1, userInfo: [NSLocalizedDescriptionKey: "核心响应超时"])
    }

    private func handleUnexpectedCoreExit() async {
        // Ignore expected core shutdown triggered by launchctl bootout during helper upgrade.
        guard !isUpgradingHelper else { return }
        stopTelemetryStreams()
        helperWatchdogTask?.cancel()
        helperWatchdogTask = nil

        // 24/7 Self-Healing Auto-Restart with 60s Crash-Loop Circuit Breaker (max 2 auto-recoveries/min)
        let now = Date()
        recentCrashDates.removeAll { now.timeIntervalSince($0) > 60 }
        recentCrashDates.append(now)

        if recentCrashDates.count <= 2 {
            let attempt = recentCrashDates.count
            let gen = lifecycleGeneration
            runState = .starting
            statusError = nil
            showToast("核心异常中断，正在自动恢复 (\(attempt)/2)…")
            try? await Task.sleep(for: .seconds(attempt))
            guard lifecycleGeneration == gen else { return }
            runState = .stopped
            await startCore()
            if isRunning {
                showToast("冰美式已自动恢复运行")
            }
            return
        }

        // Circuit breaker tripped (>=3 crashes in 60s): safely disable system proxy & surface error.
        endAppNapAssertion()
        await Task.detached { [proxyManager] in proxyManager.disableSystemProxy() }.value
        activeProxyInterfaces = []
        runState = .error
        connectedSince = nil
        statusError = "代理核心连续异常退出，已自动还原系统代理"
        showToast(statusError!)
    }

    private func beginAppNapAssertion() {
        guard appNapActivity == nil else { return }
        // Prevent macOS App Nap from throttling NWPathMonitor / wake recovery when Dashboard is closed,
        // while STILL allowing normal display & system sleep!
        appNapActivity = ProcessInfo.processInfo.beginActivity(
            options: [.background, .latencyCritical],
            reason: "Maintain active proxy supervision and wake-from-sleep network recovery"
        )
    }

    private func endAppNapAssertion() {
        if let act = appNapActivity {
            ProcessInfo.processInfo.endActivity(act)
            appNapActivity = nil
        }
    }

    private func startHelperWatchdogIfNeeded(generation gen: UInt64) {
        helperWatchdogTask?.cancel()
        helperWatchdogTask = nil
        guard runningViaHelper else { return }
        let helper = self.helperClient
        helperWatchdogTask = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if Task.isCancelled { break }
                let stillActive = await MainActor.run { [weak self] in
                    guard let self else { return false }
                    return self.lifecycleGeneration == gen && self.runningViaHelper && self.isRunning
                }
                guard stillActive else { break }
                let st = helper.queryStatus()
                if !st.running {
                    await MainActor.run { [weak self] in
                        guard let self, self.lifecycleGeneration == gen, self.runningViaHelper, self.isRunning else { return }
                        self.helperStatus = st
                        Task { await self.handleUnexpectedCoreExit() }
                    }
                    break
                }
            }
        }
    }

    func stopCore() async {
        guard runState != .stopped else { return }
        lifecycleGeneration &+= 1
        proxyApplyTask?.cancel()
        proxyApplyTask = nil
        helperWatchdogTask?.cancel()
        helperWatchdogTask = nil
        endAppNapAssertion()
        runState = .stopping
        stopTelemetryStreams()

        async let proxyReset: Void = Task.detached { [proxyManager] in
            proxyManager.disableSystemProxy()
        }.value
        async let procStop: Void = stopProcessOnly()
        _ = await (proxyReset, procStop)

        activeProxyInterfaces = []
        connectedSince = nil
        currentTraffic = TrafficSample()
        activeConnections = []
        recentClosedConnections = []
        lastKnownActiveMap = [:]
        runState = .stopped
        seedStaticGroupsFromConfig()
    }

    func synchronousEmergencyShutdown() {
        guard !didEmergencyShutdown else { return }
        didEmergencyShutdown = true
        lifecycleGeneration &+= 1
        proxyApplyTask?.cancel()
        helperWatchdogTask?.cancel()
        subscriptionAutoUpdateTask?.cancel()
        endAppNapAssertion()
        stopTelemetryStreams()
        networkMonitor.stop()
        proxyManager.disableSystemProxy()
        if runningViaHelper {
            helperClient.stopCore()
            runningViaHelper = false
        }
        if let p = userCoreProcess {
            if p.isRunning {
                p.terminate()
                let deadline = Date().addingTimeInterval(1.8)
                while p.isRunning && Date() < deadline {
                    usleep(40_000)
                }
                if p.isRunning { kill(p.processIdentifier, SIGKILL) }
            }
            userCoreProcess = nil
        }
    }

    private func stopProcessOnly() async {
        if runningViaHelper {
            await Task.detached { [helperClient] in helperClient.stopCore() }.value
            runningViaHelper = false
            refreshHelperStatus()
        }
        if let p = userCoreProcess {
            userCoreProcess = nil
            await Task.detached {
                if p.isRunning {
                    p.terminate()
                    let deadline = Date().addingTimeInterval(2.5)
                    while p.isRunning && Date() < deadline {
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                    if p.isRunning { kill(p.processIdentifier, SIGKILL) }
                }
            }.value
        }
    }

    func reloadActiveProfile() async {
        guard isRunning else {
            seedStaticGroupsFromConfig()
            return
        }
        let options = makeRuntimeConfigOptions(mixedPort: activeMixedPort, dnsPort: activeDnsPort)
        let yaml = ConfigParser.toMihomoYaml(activeProfile.rawContent, options: options)
        do {
            let url = try store.writeRuntimeYaml(yaml)
            try await api.reloadConfig(path: url.path)
            if settings.systemProxyEnabled {
                let bypass = mergedBypassDomains()
                let port = activeMixedPort
                activeProxyInterfaces = await Task.detached { [proxyManager] in
                    proxyManager.enableSystemProxy(port: port, bypassDomains: bypass)
                }.value
            }
            await syncAndRestorePoliciesWithCore()
            showToast("配置已热重载")
        } catch {
            // Fallback to full restart if listener/TUN settings changed incompatibly
            await startCore()
        }
    }

    private func handlePhysicalNetworkChange() async {
        localLanIP = SystemProxyManager.localLANIPAddress()
        guard isRunning else { return }
        let gen = lifecycleGeneration
        if runningViaHelper {
            await Task.detached { [helperClient] in helperClient.flushCaches() }.value
        } else if let p = userCoreProcess, p.isRunning {
            kill(p.processIdentifier, SIGHUP)
        }
        guard lifecycleGeneration == gen, isRunning else { return }
        if settings.systemProxyEnabled {
            let bypass = mergedBypassDomains()
            let port = activeMixedPort
            let ifaces = await Task.detached { [proxyManager] in
                proxyManager.enableSystemProxy(port: port, bypassDomains: bypass)
            }.value
            guard lifecycleGeneration == gen, isRunning else {
                await Task.detached { [proxyManager] in proxyManager.disableSystemProxy() }.value
                return
            }
            activeProxyInterfaces = ifaces
        }
    }

    // MARK: - Settings & Actions

    func setOutboundMode(_ mode: OutboundMode) {
        guard settings.outboundMode != mode else { return }
        settings.outboundMode = mode
        store.saveSettings(settings)
        if isRunning {
            Task {
                try? await api.setOutboundMode(mode)
            }
        }
    }

    func setThemeMode(_ mode: ThemeMode) {
        settings.themeMode = mode
        store.saveSettings(settings)
        applyAppAppearance()
    }

    func applyAppAppearance() {
        switch settings.themeMode {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func setSystemProxyEnabled(_ enabled: Bool) {
        settings.systemProxyEnabled = enabled
        store.saveSettings(settings)
        guard isRunning else { return }
        Task {
            if enabled {
                let bypass = mergedBypassDomains()
                let port = activeMixedPort
                activeProxyInterfaces = await Task.detached { [proxyManager] in
                    proxyManager.enableSystemProxy(port: port, bypassDomains: bypass)
                }.value
                showToast("已开启系统代理 (127.0.0.1:\(port))")
            } else {
                await Task.detached { [proxyManager] in proxyManager.disableSystemProxy() }.value
                activeProxyInterfaces = []
                showToast("已关闭系统代理")
            }
        }
    }

    func setEnhancedModeEnabled(_ enabled: Bool) {
        guard settings.enhancedModeEnabled != enabled else { return }
        settings.enhancedModeEnabled = enabled
        store.saveSettings(settings)
        if isRunning {
            Task { await startCore() }
        } else if enabled && !helperStatus.installed {
            Task {
                do {
                    try await installEnhancedHelper()
                    showToast("增强模式助手已就绪")
                } catch {
                    settings.enhancedModeEnabled = false
                    store.saveSettings(settings)
                    showToast(error.localizedDescription)
                }
            }
        }
    }

    func installEnhancedHelper() async throws {
        guard let coreBin = locateBundledBinary("iced-americano-core"),
              let helperBin = locateBundledBinary("iced-americano-helper") else {
            throw NSError(domain: "Helper", code: 1, userInfo: [NSLocalizedDescriptionKey: "未找到内置增强模式助手二进制"])
        }
        // Run Touch ID / admin authorization off MainActor so the window stays fluid.
        try await Task.detached(priority: .userInitiated) { [helperClient] in
            try helperClient.installHelper(coreBinaryURL: coreBin, helperBinaryURL: helperBin)
        }.value

        // Poll helper socket with gentle backoff up to 2.5s for launchd bootstrap readiness.
        for delayMs in [180, 250, 400, 600, 900] {
            try? await Task.sleep(for: .milliseconds(delayMs))
            let st = await Task.detached { [helperClient] in helperClient.queryStatus() }.value
            helperStatus = st
            if st.installed {
                helperNeedsUpdate = false
                return
            }
        }
        throw NSError(domain: "Helper", code: 2, userInfo: [NSLocalizedDescriptionKey: "助手安装完成但暂未响应，请重试"])
    }

    func upgradeEnhancedHelper() async throws {
        guard !isUpgradingHelper else { return }
        isUpgradingHelper = true
        defer { isUpgradingHelper = false }

        let wasRunningViaHelper = runningViaHelper && isRunning
        // Authorize & install FIRST so cancelling Touch ID leaves the active proxy 100% untouched.
        // Once authorized, launchctl bootout cleanly terminates the old helper + core before bootstrapping the new one.
        try await installEnhancedHelper()
        if wasRunningViaHelper {
            runState = .stopped
            await startCore()
        }
        showToast("已同步新版增强模式内核与助手")
    }

    func uninstallEnhancedHelper() {
        Task {
            if runningViaHelper {
                await stopCore()
            }
            settings.enhancedModeEnabled = false
            store.saveSettings(settings)
            do {
                try await Task.detached(priority: .userInitiated) { [helperClient] in
                    try helperClient.uninstallHelper()
                }.value
                helperStatus = HelperStatus(installed: false)
                helperNeedsUpdate = false
                showToast("已卸载增强模式助手")
            } catch {
                showToast("卸载失败：\(error.localizedDescription)")
            }
        }
    }

    func setAllowLan(_ allow: Bool) {
        settings.allowLan = allow
        store.saveSettings(settings)
        localLanIP = SystemProxyManager.localLANIPAddress()
        if isRunning { Task { await reloadActiveProfile() } }
    }

    func setMixedPort(_ port: Int) {
        let clamped = min(max(port, 1024), 65535)
        guard settings.mixedPort != clamped else { return }
        settings.mixedPort = clamped
        store.saveSettings(settings)
        if isRunning {
            activeMixedPort = Self.findAvailableLoopbackPort(preferred: clamped, avoiding: controllerPort)
            Task { await reloadActiveProfile() }
        }
    }

    func setIPv6Enabled(_ enabled: Bool) {
        settings.ipv6Enabled = enabled
        store.saveSettings(settings)
        if isRunning { Task { await startCore() } }
    }

    func setFakeIpEnabled(_ enabled: Bool) {
        settings.fakeIpEnabled = enabled
        store.saveSettings(settings)
        if isRunning { Task { await reloadActiveProfile() } }
    }

    func setProcessMatchEnabled(_ enabled: Bool) {
        guard settings.processMatchEnabled != enabled else { return }
        settings.processMatchEnabled = enabled
        store.saveSettings(settings)
        if isRunning { Task { await reloadActiveProfile() } }
    }

    func setTunStrictRoute(_ strict: Bool) {
        guard settings.tunStrictRoute != strict else { return }
        settings.tunStrictRoute = strict
        store.saveSettings(settings)
        if isRunning && settings.enhancedModeEnabled {
            Task { await startCore() }
        }
    }

    func setAutoUpdateSubscriptions(_ enabled: Bool) {
        guard settings.autoUpdateSubscriptions != enabled else { return }
        settings.autoUpdateSubscriptions = enabled
        store.saveSettings(settings)
        if enabled {
            startSubscriptionAutoUpdateLoop()
        } else {
            subscriptionAutoUpdateTask?.cancel()
            subscriptionAutoUpdateTask = nil
        }
    }

    // MARK: - Persistent Local Override Layer

    func saveLocalOverrides(_ updated: LocalOverrideConfig, forceCoreRestart: Bool = false, toast: String? = "本地覆写已保存") {
        let cleaned = LocalOverrideConfig(
            prependRules: updated.prependRules.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty },
            customHosts: updated.customHosts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty },
            extraSkipProxy: updated.extraSkipProxy.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty },
            extraFakeIpFilters: updated.extraFakeIpFilters.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty },
            extraRouteExcludes: updated.extraRouteExcludes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        )
        let routeExcludesChanged = cleaned.extraRouteExcludes != localOverrides.extraRouteExcludes
        localOverrides = cleaned
        store.saveLocalOverrides(cleaned)

        // Auto-enable process matching if the user added any PROCESS-NAME / PROCESS-PATH rule
        let needsProcess = cleaned.prependRules.contains { line in
            let u = line.uppercased()
            return u.hasPrefix("PROCESS-NAME,") || u.hasPrefix("PROCESS-PATH,")
        }
        if needsProcess && !settings.processMatchEnabled {
            settings.processMatchEnabled = true
            store.saveSettings(settings)
        }

        if isRunning {
            Task {
                if (routeExcludesChanged || forceCoreRestart) && settings.enhancedModeEnabled {
                    await startCore()
                } else {
                    await reloadActiveProfile()
                }
            }
        }
        if let toast { showToast(toast) }
    }

    func addOverrideRule(_ ruleLine: String, toast: String? = nil) {
        let clean = ruleLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var next = localOverrides
        next.prependRules.removeAll { $0.caseInsensitiveCompare(clean) == .orderedSame }
        next.prependRules.insert(clean, at: 0)
        saveLocalOverrides(next, toast: toast ?? "已添加到本地置顶规则：\(clean)")
    }

    func removeOverrideRule(at index: Int) {
        guard localOverrides.prependRules.indices.contains(index) else { return }
        var next = localOverrides
        next.prependRules.remove(at: index)
        saveLocalOverrides(next, toast: "已移除覆写规则")
    }

    func applyDevCoexistencePreset() {
        var next = localOverrides
        let devFakeIp = ["*.internal", "*.corp", "*.lan", "*.ts.net", "host.docker.internal", "*.orb.local"]
        let devSkip = ["*.internal", "*.corp", "host.docker.internal", "*.orb.local", "*.ts.net"]
        for d in devFakeIp where !next.extraFakeIpFilters.contains(where: { $0.caseInsensitiveCompare(d) == .orderedSame }) {
            next.extraFakeIpFilters.append(d)
        }
        for d in devSkip where !next.extraSkipProxy.contains(where: { $0.caseInsensitiveCompare(d) == .orderedSame }) {
            next.extraSkipProxy.append(d)
        }
        let strictRouteChanged = settings.tunStrictRoute != false
        settings.tunStrictRoute = false
        store.saveSettings(settings)
        saveLocalOverrides(next, forceCoreRestart: strictRouteChanged, toast: "已应用 VPN / Docker / 内网共存预设")
    }

    func setShowMenuBarSpeed(_ show: Bool) {
        settings.showMenuBarSpeed = show
        store.saveSettings(settings)
        updateTelemetryStreams()
    }

    func setAutoStartCore(_ enabled: Bool) {
        settings.autoStartCore = enabled
        store.saveSettings(settings)
    }

    @discardableResult
    func setLatencyTestUrl(_ url: String) -> Bool {
        let clean = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.lowercased().hasPrefix("http://") || clean.lowercased().hasPrefix("https://"),
              URL(string: clean)?.host != nil else { return false }
        settings.latencyTestUrl = clean
        store.saveSettings(settings)
        return true
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                settings.launchAtLogin = enabled
                store.saveSettings(settings)
            } catch {
                showToast("设置开机自启动失败：\(error.localizedDescription)")
            }
        }
    }

    func flushDnsCache() {
        Task {
            await api.flushFakeIpAndDns()
            if runningViaHelper {
                await Task.detached { [helperClient] in helperClient.flushCaches() }.value
            } else if let p = userCoreProcess, p.isRunning {
                kill(p.processIdentifier, SIGHUP)
            }
            showToast("已刷新 DNS 与路由缓存")
        }
    }

    func terminalNoProxyValue() -> String {
        let defaults = ["localhost", "127.0.0.1", "::1", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", ".local"]
        let allowedChars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._:/-")
        var merged: [String] = []
        var seen = Set<String>()
        for raw in (defaults + localOverrides.extraSkipProxy) {
            var item = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if item.hasPrefix("*.") {
                // Convert Surge/macOS wildcard '*.corp' to curl/Go standard '.corp'
                item = String(item.dropFirst())
            }
            // Reject entries containing quotes, spaces, semicolons, or shell metacharacters
            guard !item.isEmpty, item.unicodeScalars.allSatisfy({ allowedChars.contains($0) }) else { continue }
            if seen.insert(item.lowercased()).inserted {
                merged.append(item)
            }
        }
        return merged.joined(separator: ",")
    }

    private static func shellSingleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    func terminalProxyCommand(fish: Bool = false, unset: Bool = false) -> String {
        if unset {
            if fish {
                return "set -e http_proxy https_proxy all_proxy no_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY"
            }
            return "unset http_proxy https_proxy all_proxy no_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY"
        }
        let p = effectiveMixedPort
        let quotedNoProxy = Self.shellSingleQuote(terminalNoProxyValue())
        if fish {
            return "set -gx https_proxy http://127.0.0.1:\(p); set -gx http_proxy http://127.0.0.1:\(p); set -gx all_proxy socks5://127.0.0.1:\(p); set -gx no_proxy \(quotedNoProxy); set -gx NO_PROXY \(quotedNoProxy)"
        }
        return "export https_proxy=http://127.0.0.1:\(p) http_proxy=http://127.0.0.1:\(p) all_proxy=socks5://127.0.0.1:\(p) no_proxy=\(quotedNoProxy) NO_PROXY=\(quotedNoProxy)"
    }

    func copyTerminalProxyCommand(fish: Bool = false) {
        let cmd = terminalProxyCommand(fish: fish, unset: false)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        showToast("已复制终端代理命令（含 no_proxy）")
    }

    func copyTerminalUnsetCommand(fish: Bool = false) {
        let cmd = terminalProxyCommand(fish: fish, unset: true)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        showToast("已复制取消终端代理命令")
    }

    // MARK: - Proxies & Latency Testing

    func syncAndRestorePoliciesWithCore() async {
        guard isRunning else { return }
        let profileId = activeProfile.id
        do {
            let (initialGroups, initialNodes) = try await api.fetchProxies()
            let saved = selectedPolicies

            // Determine which groups differ from the user's persisted selections
            var toApply: [(group: String, proxy: String)] = []
            for g in initialGroups {
                if let desired = saved[g.name], !desired.isEmpty,
                   g.all.contains(desired), g.now != desired {
                    toApply.append((g.name, desired))
                }
            }

            if !toApply.isEmpty {
                await withTaskGroup(of: Void.self) { tg in
                    for item in toApply {
                        tg.addTask { [api] in
                            try? await api.selectProxy(group: item.group, proxy: item.proxy)
                        }
                    }
                }
                await refreshProxiesFromCore()
                return
            }

            // If no local policy history existed yet, migrate any non-default selector choices already in core cache.db
            if saved.isEmpty {
                var migrated: [String: String] = [:]
                for g in initialGroups where g.type.lowercased() == "selector" {
                    if !g.now.isEmpty, g.now != g.all.first {
                        migrated[g.name] = g.now
                    }
                }
                if !migrated.isEmpty && activeProfile.id == profileId {
                    selectedPolicies = migrated
                    store.saveSelectedPolicies(profileId: profileId, selections: migrated)
                }
            }

            applyFetchedProxies(groups: initialGroups, nodes: initialNodes)
        } catch {
            // Keep existing list on transient error
        }
    }

    func refreshProxiesFromCore() async {
        guard isRunning else { return }
        do {
            let (liveGroups, liveNodes) = try await api.fetchProxies()
            applyFetchedProxies(groups: liveGroups, nodes: liveNodes)
        } catch {
            // Keep existing list on transient error
        }
    }

    private func applyFetchedProxies(groups liveGroups: [ProxyGroupUI], nodes liveNodes: [String: ProxyNodeUI]) {
        // Preserve the config's group ordering!
        let configOrder = Dictionary(uniqueKeysWithValues: parsedActiveConfig.proxyGroups.enumerated().map { ($1.name, $0) })
        let ordered = liveGroups.filter { !$0.hidden }.sorted { a, b in
            (configOrder[a.name] ?? Int.max) < (configOrder[b.name] ?? Int.max)
        }
        proxyGroups = ordered
        proxyNodes = liveNodes
    }

    func selectProxy(groupName: String, proxyName: String) {
        let profileId = activeProfile.id
        let previousSelection = selectedPolicies[groupName]
        let previousUI = proxyGroups.first(where: { $0.name == groupName })?.now

        if let idx = proxyGroups.firstIndex(where: { $0.name == groupName }) {
            proxyGroups[idx].now = proxyName
        }
        selectedPolicies[groupName] = proxyName
        store.saveSelectedPolicy(profileId: profileId, groupName: groupName, proxyName: proxyName)

        guard isRunning else { return }
        Task {
            do {
                try await api.selectProxy(group: groupName, proxy: proxyName)
                // Only refresh if user hasn't already switched this group again
                if self.activeProfile.id == profileId, self.selectedPolicies[groupName] == proxyName {
                    await refreshProxiesFromCore()
                }
            } catch {
                if self.activeProfile.id == profileId, self.selectedPolicies[groupName] == proxyName {
                    if let prev = previousSelection {
                        self.selectedPolicies[groupName] = prev
                    } else {
                        self.selectedPolicies.removeValue(forKey: groupName)
                    }
                    self.store.saveSelectedPolicies(profileId: profileId, selections: self.selectedPolicies)
                    if let prevUI = previousUI, let idx = self.proxyGroups.firstIndex(where: { $0.name == groupName }) {
                        self.proxyGroups[idx].now = prevUI
                    }
                }
                showToast("切换节点失败")
            }
        }
    }

    func testGroupDelay(_ groupName: String) {
        guard isRunning else {
            showToast("请先启动后再测速")
            return
        }
        guard let idx = proxyGroups.firstIndex(where: { $0.name == groupName }) else { return }
        proxyGroups[idx].isTesting = true
        let members = proxyGroups[idx].all
        let testUrl = settings.latencyTestUrl

        Task {
            defer {
                if let i = proxyGroups.firstIndex(where: { $0.name == groupName }) {
                    proxyGroups[i].isTesting = false
                }
            }
            if let batch = await api.testGroupDelay(group: groupName, testUrl: testUrl) {
                for (k, v) in batch {
                    proxyNodes[k, default: ProxyNodeUI(name: k, type: "Proxy")].delayMs = v
                }
                return
            }
            // Fallback bounded-concurrency per-node test (max 4 concurrent)
            let results = await testNodesConcurrently(names: members, testUrl: testUrl)
            for (k, v) in results {
                proxyNodes[k, default: ProxyNodeUI(name: k, type: "Proxy")].delayMs = v
            }
        }
    }

    func testAllGroupsDelay() {
        guard isRunning else {
            showToast("请先启动后再测速")
            return
        }
        guard !isTestingAllGroups else { return }
        isTestingAllGroups = true
        let names = proxyGroups.map(\.name)
        let testUrl = settings.latencyTestUrl
        Task {
            defer { isTestingAllGroups = false }
            for name in names {
                guard isRunning else { break }
                if let i = proxyGroups.firstIndex(where: { $0.name == name }) {
                    proxyGroups[i].isTesting = true
                }
                if let batch = await api.testGroupDelay(group: name, testUrl: testUrl) {
                    for (k, v) in batch {
                        proxyNodes[k, default: ProxyNodeUI(name: k, type: "Proxy")].delayMs = v
                    }
                } else if let members = proxyGroups.first(where: { $0.name == name })?.all {
                    let results = await testNodesConcurrently(names: members, testUrl: testUrl)
                    for (k, v) in results {
                        proxyNodes[k, default: ProxyNodeUI(name: k, type: "Proxy")].delayMs = v
                    }
                }
                if let i = proxyGroups.firstIndex(where: { $0.name == name }) {
                    proxyGroups[i].isTesting = false
                }
            }
            if isRunning {
                showToast("全部策略组测速完成")
            }
        }
    }

    func testSingleProxy(_ name: String) {
        guard isRunning else { return }
        Task {
            let ms = await api.testProxyDelay(name: name, testUrl: settings.latencyTestUrl)
            proxyNodes[name, default: ProxyNodeUI(name: name, type: "Proxy")].delayMs = ms
        }
    }

    private func testNodesConcurrently(names: [String], testUrl: String) async -> [String: Int] {
        var results: [String: Int] = [:]
        let filtered = names.filter { !["DIRECT", "REJECT", "REJECT-DROP"].contains($0.uppercased()) }
        await withTaskGroup(of: (String, Int).self) { group in
            var iter = filtered.makeIterator()
            for _ in 0..<4 {
                if let next = iter.next() {
                    group.addTask { [api] in (next, await api.testProxyDelay(name: next, testUrl: testUrl)) }
                }
            }
            while let (name, ms) = await group.next() {
                results[name] = ms
                if let next = iter.next() {
                    group.addTask { [api] in (next, await api.testProxyDelay(name: next, testUrl: testUrl)) }
                }
            }
        }
        return results
    }

    // MARK: - Profiles Management

    func selectProfile(_ id: String) {
        guard settings.activeProfileId != id, profiles.contains(where: { $0.id == id }) else { return }
        settings.activeProfileId = id
        store.saveSettings(settings)
        parsedActiveConfig = ConfigParser.parse(activeProfile.rawContent)
        selectedPolicies = store.loadSelectedPolicies(for: activeProfile.id)
        if isRunning {
            Task { await reloadActiveProfile() }
        } else {
            seedStaticGroupsFromConfig()
        }
        showToast("已切换配置：\(activeProfile.name)")
    }

    func importProfileFromUrl(_ urlString: String, customName: String = "") {
        let clean = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.lowercased().hasPrefix("http://") || clean.lowercased().hasPrefix("https://") else {
            showToast("请输入有效的 http(s) 订阅链接")
            return
        }
        isBusy = true
        let fallbackPort = isRunning ? effectiveMixedPort : nil
        Task {
            defer { isBusy = false }
            do {
                let (suggested, content, usage, usedProxy) = try await api.downloadSubscription(urlString: clean, proxyPort: fallbackPort)
                let rawLast = URL(string: clean)?.lastPathComponent.split(separator: "?").first.map(String.init) ?? ""
                let fallbackName = (rawLast.isEmpty || rawLast == "/") ? "订阅配置.conf" : rawLast
                let finalName = customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? (suggested ?? fallbackName)
                    : customName.trimmingCharacters(in: .whitespacesAndNewlines)
                let parsed = ConfigParser.parse(content)
                let profile = store.buildProfile(
                    id: UUID().uuidString,
                    name: finalName,
                    rawContent: content,
                    sourceUrl: clean,
                    preParsed: parsed,
                    subscriptionUsage: usage
                )
                profiles.insert(profile, at: 0)
                settings.activeProfileId = profile.id
                store.saveProfiles(profiles)
                store.saveSettings(settings)
                parsedActiveConfig = parsed
                selectedPolicies = store.loadSelectedPolicies(for: profile.id)
                if isRunning {
                    await reloadActiveProfile()
                } else {
                    seedStaticGroupsFromConfig()
                }
                showToast("已导入 \(profile.name)（\(profile.proxyCount) 节点\(usedProxy ? " · 代理通道" : "")）")
            } catch {
                showToast("订阅下载失败：\(error.localizedDescription)")
            }
        }
    }

    func importProfileFromText(name: String, rawContent: String) {
        let trimmed = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showToast("配置内容不能为空")
            return
        }
        let normalized = ConfigParser.parseShareUriLinesIfNeeded(trimmed) ?? trimmed
        let parsed = ConfigParser.parse(normalized)
        let defaultName = parsed.isRawYaml ? "自建节点.yaml" : "本地配置.conf"
        let profile = store.buildProfile(
            id: UUID().uuidString,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? defaultName : name,
            rawContent: normalized,
            sourceUrl: nil,
            preParsed: parsed
        )
        profiles.insert(profile, at: 0)
        settings.activeProfileId = profile.id
        store.saveProfiles(profiles)
        store.saveSettings(settings)
        parsedActiveConfig = parsed
        selectedPolicies = store.loadSelectedPolicies(for: profile.id)
        if isRunning {
            Task { await reloadActiveProfile() }
        } else {
            seedStaticGroupsFromConfig()
        }
        showToast("已导入 \(profile.name)（\(profile.proxyCount) 节点）")
    }

    func importProfileFromFile(_ fileURL: URL) {
        let access = fileURL.startAccessingSecurityScopedResource()
        defer { if access { fileURL.stopAccessingSecurityScopedResource() } }
        do {
            let content = try String(contentsOf: fileURL, encoding: .utf8)
            importProfileFromText(name: fileURL.lastPathComponent, rawContent: content)
        } catch {
            showToast("读取配置文件失败：\(error.localizedDescription)")
        }
    }

    func refreshSubscription(_ profile: ConfigProfile, silent: Bool = false) {
        guard let url = profile.sourceUrl, !url.isEmpty else {
            if !silent { showToast("该配置不是远程托管订阅") }
            return
        }
        if !silent { isBusy = true }
        let fallbackPort = isRunning ? effectiveMixedPort : nil
        Task {
            defer { if !silent { isBusy = false } }
            do {
                let (_, content, usage, usedProxy) = try await api.downloadSubscription(urlString: url, proxyPort: fallbackPort)
                guard let idx = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
                let latest = profiles[idx]
                let contentChanged = (content != latest.rawContent)
                let updated = store.buildProfile(
                    id: latest.id,
                    name: latest.name,
                    rawContent: content,
                    sourceUrl: latest.sourceUrl ?? url,
                    subscriptionUsage: usage ?? latest.subscriptionUsage
                )
                profiles[idx] = updated
                store.saveProfiles(profiles)
                if settings.activeProfileId == latest.id && contentChanged {
                    parsedActiveConfig = ConfigParser.parse(updated.rawContent)
                    if isRunning { await reloadActiveProfile() } else { seedStaticGroupsFromConfig() }
                }
                if !silent {
                    showToast("已更新 \(updated.name)（\(updated.proxyCount) 节点\(usedProxy ? " · 代理通道" : "")）")
                }
            } catch {
                if !silent { showToast("更新失败：\(error.localizedDescription)") }
            }
        }
    }

    private static func extractManagedIntervalSec(from rawContent: String) -> Int {
        guard let firstLine = rawContent.split(maxSplits: 1, whereSeparator: \.isNewline).first else {
            return 86400
        }
        let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("#!managed-config") else { return 86400 }
        for tok in trimmed.split(whereSeparator: \.isWhitespace) {
            if tok.lowercased().hasPrefix("interval="),
               let v = Int(tok.dropFirst("interval=".count)), v > 0 {
                return v
            }
        }
        return 86400
    }

    private func startSubscriptionAutoUpdateLoop() {
        subscriptionAutoUpdateTask?.cancel()
        subscriptionAutoUpdateTask = nil
        guard settings.autoUpdateSubscriptions else { return }

        subscriptionAutoUpdateTask = Task { [weak self] in
            // Initial check 20s after app launch, then every 30 minutes
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled {
                guard let self else { break }
                if self.settings.autoUpdateSubscriptions {
                    await self.refreshStaleSubscriptionsSilently()
                }
                try? await Task.sleep(for: .seconds(1800))
            }
        }
    }

    private func refreshStaleSubscriptionsSilently() async {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let defaultIntervalSec = max(3600, settings.subscriptionUpdateIntervalHours * 3600)
        let snapshot = profiles
        for profile in snapshot {
            guard let url = profile.sourceUrl, !url.isEmpty else { continue }
            let managedSec = Self.extractManagedIntervalSec(from: profile.rawContent)
            let intervalSec = max(3600, min(managedSec, defaultIntervalSec))
            let ageSec = (nowMs - profile.updatedAtMs) / 1000
            if ageSec >= Int64(intervalSec) {
                let fallbackPort = isRunning ? effectiveMixedPort : nil
                if let (_, content, usage, _) = try? await api.downloadSubscription(urlString: url, proxyPort: fallbackPort) {
                    guard let idx = profiles.firstIndex(where: { $0.id == profile.id }) else { continue }
                    let latest = profiles[idx]
                    let contentChanged = (content != latest.rawContent)
                    let updated = store.buildProfile(
                        id: latest.id,
                        name: latest.name,
                        rawContent: content,
                        sourceUrl: latest.sourceUrl ?? url,
                        subscriptionUsage: usage ?? latest.subscriptionUsage
                    )
                    profiles[idx] = updated
                    store.saveProfiles(profiles)
                    if settings.activeProfileId == latest.id && contentChanged {
                        parsedActiveConfig = ConfigParser.parse(updated.rawContent)
                        if isRunning { await reloadActiveProfile() } else { seedStaticGroupsFromConfig() }
                    }
                }
            }
        }
    }

    func updateProfileContent(_ profile: ConfigProfile, newName: String, newRaw: String) {
        let updated = store.buildProfile(
            id: profile.id,
            name: newName,
            rawContent: newRaw,
            sourceUrl: profile.sourceUrl,
            subscriptionUsage: profile.subscriptionUsage
        )
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[idx] = updated
            store.saveProfiles(profiles)
            if settings.activeProfileId == profile.id {
                parsedActiveConfig = ConfigParser.parse(updated.rawContent)
                if isRunning {
                    Task { await reloadActiveProfile() }
                } else {
                    seedStaticGroupsFromConfig()
                }
            }
            showToast("配置已保存")
        }
    }

    func deleteProfile(_ id: String) {
        guard profiles.count > 1 else {
            showToast("至少保留一份配置文件")
            return
        }
        let wasActive = (settings.activeProfileId == id)
        profiles.removeAll { $0.id == id }
        store.saveProfiles(profiles)
        store.removeSelectedPolicies(for: id)
        if wasActive, let first = profiles.first {
            settings.activeProfileId = first.id
            store.saveSettings(settings)
            parsedActiveConfig = ConfigParser.parse(first.rawContent)
            selectedPolicies = store.loadSelectedPolicies(for: first.id)
            if isRunning { Task { await reloadActiveProfile() } } else { seedStaticGroupsFromConfig() }
        }
        showToast("已删除配置")
    }

    func previewConvertedYaml(_ raw: String) -> String {
        ConfigParser.toMihomoYaml(raw, options: makeRuntimeConfigOptions(mixedPort: settings.mixedPort, dnsPort: activeDnsPort))
    }

    // MARK: - Diagnostics & Connections

    func runDiagnostics() {
        guard !diagnostics.isRunning else { return }
        diagnostics.isRunning = true
        let proxyPort = isRunning ? effectiveMixedPort : nil
        Task {
            let res = await api.runDiagnostics(proxyPort: proxyPort)
            diagnostics = res
        }
    }

    func closeConnection(_ id: String) {
        Task { await api.closeConnection(id: id) }
    }

    func closeAllConnections() {
        Task {
            await api.closeAllConnections()
            showToast("已断开全部活跃连接")
        }
    }

    func clearLogs() {
        logs.removeAll()
    }

    func showToast(_ msg: String) {
        toastMessage = msg
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.4))
            if !Task.isCancelled {
                toastMessage = nil
            }
        }
    }

    // MARK: - Event-Driven Telemetry Streams (Zero Idle CPU)

    private func updateTelemetryStreams() {
        guard isRunning else {
            stopTelemetryStreams()
            return
        }

        let needTraffic = isDashboardVisible || isMenuPopoverOpen || settings.showMenuBarSpeed
        let needConnections = isDashboardVisible || isMenuPopoverOpen
        let needLogs = isDashboardVisible && isActivityTabActive

        if needTraffic {
            if trafficTask == nil { startTrafficStream() }
        } else {
            trafficTask?.cancel()
            trafficTask = nil
        }

        if needConnections {
            if connectionsTask == nil { startConnectionsStream() }
        } else {
            connectionsTask?.cancel()
            connectionsTask = nil
            lastKnownActiveMap = [:]
        }

        if needLogs {
            if logsTask == nil { startLogsStream() }
        } else {
            logsTask?.cancel()
            logsTask = nil
        }
    }

    private func stopTelemetryStreams() {
        trafficTask?.cancel(); trafficTask = nil
        connectionsTask?.cancel(); connectionsTask = nil
        logsTask?.cancel(); logsTask = nil
    }

    private nonisolated static func receiveCancellable(_ ws: URLSessionWebSocketTask) async throws -> URLSessionWebSocketTask.Message {
        try await withTaskCancellationHandler {
            try await ws.receive()
        } onCancel: {
            ws.cancel(with: .goingAway, reason: nil)
        }
    }

    private func startTrafficStream() {
        let apiClient = self.api
        let helper = self.helperClient
        trafficTask = Task.detached(priority: .utility) { [weak self] in
            var backoffMs: UInt64 = 800
            var consecutiveFailures = 0
            while !Task.isCancelled {
                let running = await MainActor.run { [weak self] in self?.isRunning ?? false }
                guard running, let ws = apiClient.makeWebSocket("/traffic") else { break }
                ws.resume()
                defer { ws.cancel(with: .normalClosure, reason: nil) }

                var receivedAny = false
                while !Task.isCancelled {
                    do {
                        let msg = try await Self.receiveCancellable(ws)
                        receivedAny = true
                        backoffMs = 800
                        consecutiveFailures = 0
                        if case .string(let text) = msg,
                           let data = text.data(using: .utf8),
                           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                            let up = (obj["up"] as? NSNumber)?.int64Value ?? 0
                            let down = (obj["down"] as? NSNumber)?.int64Value ?? 0
                            let sample = TrafficSample(upBytesPerSec: up, downBytesPerSec: down)
                            await MainActor.run { [weak self] in
                                guard let self, self.isRunning else { return }
                                self.currentTraffic = sample
                                self.trafficHistory.append(sample)
                                if self.trafficHistory.count > 90 {
                                    self.trafficHistory.removeFirst(self.trafficHistory.count - 90)
                                }
                            }
                        }
                    } catch {
                        break
                    }
                }
                if Task.isCancelled { break }
                if !receivedAny {
                    consecutiveFailures += 1
                    // Watchdog for Enhanced Mode: detect helper-managed core crash cleanly.
                    let viaHelper = await MainActor.run { [weak self] in (self?.runningViaHelper ?? false) && (self?.isRunning ?? false) }
                    if viaHelper && consecutiveFailures >= 2 {
                        let st = helper.queryStatus()
                        if !st.running {
                            await MainActor.run { [weak self] in
                                guard let self, self.runningViaHelper, self.isRunning else { return }
                                self.helperStatus = st
                                Task { await self.handleUnexpectedCoreExit() }
                            }
                            break
                        }
                    }
                }
                try? await Task.sleep(for: .milliseconds(backoffMs))
                backoffMs = min(backoffMs * 2, 10_000)
            }
        }
    }

    private func startConnectionsStream() {
        let apiClient = self.api
        connectionsTask = Task.detached(priority: .utility) { [weak self] in
            var backoffMs: UInt64 = 800
            let isoFormatter = ISO8601DateFormatter()
            isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let isoFallback = ISO8601DateFormatter()

            while !Task.isCancelled {
                let running = await MainActor.run { [weak self] in self?.isRunning ?? false }
                guard running, let ws = apiClient.makeWebSocket("/connections") else { break }
                ws.resume()
                defer { ws.cancel(with: .normalClosure, reason: nil) }
                await MainActor.run { [weak self] in self?.lastKnownActiveMap = [:] }
                var startDateCache: [String: Date] = [:]

                while !Task.isCancelled {
                    do {
                        let msg = try await Self.receiveCancellable(ws)
                        backoffMs = 800
                        if case .string(let text) = msg,
                           let data = text.data(using: .utf8),
                           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                            let upTotal = (obj["uploadTotal"] as? NSNumber)?.int64Value ?? 0
                            let downTotal = (obj["downloadTotal"] as? NSNumber)?.int64Value ?? 0
                            let rawList = (obj["connections"] as? [[String: Any]]) ?? []

                            var parsed: [ActiveConnection] = []
                            parsed.reserveCapacity(rawList.count)
                            var currentMap: [String: ActiveConnection] = [:]
                            var nextDateCache: [String: Date] = [:]
                            nextDateCache.reserveCapacity(rawList.count)

                            for item in rawList {
                                guard let id = item["id"] as? String else { continue }
                                let meta = (item["metadata"] as? [String: Any]) ?? [:]
                                let startDate: Date
                                if let cached = startDateCache[id] {
                                    startDate = cached
                                } else {
                                    let startStr = (item["start"] as? String) ?? ""
                                    startDate = isoFormatter.date(from: startStr) ?? isoFallback.date(from: startStr) ?? Date()
                                }
                                nextDateCache[id] = startDate
                                let conn = ActiveConnection(
                                    id: id,
                                    host: (meta["host"] as? String) ?? "",
                                    destinationIP: (meta["destinationIP"] as? String) ?? "",
                                    destinationPort: (meta["destinationPort"] as? String) ?? "",
                                    sourceIP: (meta["sourceIP"] as? String) ?? "",
                                    sourcePort: (meta["sourcePort"] as? String) ?? "",
                                    network: ((meta["network"] as? String) ?? "tcp").uppercased(),
                                    connectionType: (meta["type"] as? String) ?? "",
                                    process: (meta["process"] as? String) ?? "",
                                    processPath: (meta["processPath"] as? String) ?? "",
                                    rule: (item["rule"] as? String) ?? "",
                                    rulePayload: (item["rulePayload"] as? String) ?? "",
                                    chains: (item["chains"] as? [String]) ?? [],
                                    uploadBytes: (item["upload"] as? NSNumber)?.int64Value ?? 0,
                                    downloadBytes: (item["download"] as? NSNumber)?.int64Value ?? 0,
                                    startDate: startDate,
                                    isActive: true
                                )
                                parsed.append(conn)
                                currentMap[id] = conn
                            }
                            startDateCache = nextDateCache

                            let finalParsed = parsed
                            let finalMap = currentMap
                            await MainActor.run { [weak self] in
                                guard let self, self.isRunning else { return }
                                var newlyClosed: [ActiveConnection] = []
                                for (oldId, var oldConn) in self.lastKnownActiveMap where finalMap[oldId] == nil {
                                    oldConn.isActive = false
                                    newlyClosed.append(oldConn)
                                }
                                if !newlyClosed.isEmpty {
                                    self.recentClosedConnections.insert(contentsOf: newlyClosed.prefix(250), at: 0)
                                    if self.recentClosedConnections.count > 250 {
                                        self.recentClosedConnections.removeLast(self.recentClosedConnections.count - 250)
                                    }
                                }
                                self.lastKnownActiveMap = finalMap
                                self.totalUploadBytes = upTotal
                                self.totalDownloadBytes = downTotal
                                self.activeConnections = finalParsed
                            }
                        }
                    } catch {
                        break
                    }
                }
                if Task.isCancelled { break }
                try? await Task.sleep(for: .milliseconds(backoffMs))
                backoffMs = min(backoffMs * 2, 10_000)
            }
        }
    }

    private func startLogsStream() {
        let apiClient = self.api
        logsTask = Task.detached(priority: .utility) { [weak self] in
            var backoffMs: UInt64 = 1000
            let timeFmt = DateFormatter()
            timeFmt.dateFormat = "HH:mm:ss"
            var localSeq: Int64 = await MainActor.run { [weak self] in self?.logSequence ?? 0 }

            while !Task.isCancelled {
                let running = await MainActor.run { [weak self] in self?.isRunning ?? false }
                guard running, let ws = apiClient.makeWebSocket("/logs?level=info") else { break }
                ws.resume()
                defer { ws.cancel(with: .normalClosure, reason: nil) }
                var pending: [CoreLogEntry] = []
                var lastFlush = ContinuousClock.now - .seconds(1)

                while !Task.isCancelled {
                    do {
                        let msg = try await Self.receiveCancellable(ws)
                        backoffMs = 1000
                        if case .string(let text) = msg,
                           let data = text.data(using: .utf8),
                           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                           let payload = obj["payload"] as? String {
                            let level = ((obj["type"] as? String) ?? "info").uppercased()
                            localSeq += 1
                            pending.append(CoreLogEntry(
                                id: localSeq,
                                timestamp: timeFmt.string(from: Date()),
                                level: level,
                                payload: payload
                            ))
                            if pending.count >= 20 || lastFlush.duration(to: .now) >= .milliseconds(250) {
                                let batch = pending
                                let seq = localSeq
                                pending.removeAll(keepingCapacity: true)
                                lastFlush = .now
                                await MainActor.run { [weak self] in
                                    guard let self, self.isRunning else { return }
                                    self.logSequence = seq
                                    self.logs.insert(contentsOf: batch.reversed(), at: 0)
                                    if self.logs.count > 500 {
                                        self.logs.removeLast(self.logs.count - 500)
                                    }
                                }
                            }
                        }
                    } catch {
                        break
                    }
                }
                if !pending.isEmpty {
                    let batch = pending
                    let seq = localSeq
                    await MainActor.run { [weak self] in
                        guard let self, self.isRunning else { return }
                        self.logSequence = seq
                        self.logs.insert(contentsOf: batch.reversed(), at: 0)
                        if self.logs.count > 500 {
                            self.logs.removeLast(self.logs.count - 500)
                        }
                    }
                }
                if Task.isCancelled { break }
                try? await Task.sleep(for: .milliseconds(backoffMs))
                backoffMs = min(backoffMs * 2, 10_000)
            }
        }
    }

    // MARK: - Helpers

    private static func findAvailableLoopbackPort(preferred: Int, avoiding: Int = -1) -> Int {
        if preferred != avoiding && isTcpPortAvailable(preferred) { return preferred }
        for candidate in (preferred + 1)...(preferred + 64) {
            if candidate != avoiding && isTcpPortAvailable(candidate) { return candidate }
        }
        return preferred
    }

    private static func findAvailableUdpAndTcpPort(preferred: Int, avoiding: [Int]) -> Int {
        if !avoiding.contains(preferred) && isTcpPortAvailable(preferred) && isUdpPortAvailable(preferred) {
            return preferred
        }
        for candidate in (preferred + 1)...(preferred + 64) {
            if !avoiding.contains(candidate) && isTcpPortAvailable(candidate) && isUdpPortAvailable(candidate) {
                return candidate
            }
        }
        return preferred + 100
    }

    private static func isTcpPortAvailable(_ port: Int) -> Bool {
        // Check INADDR_ANY (0.0.0.0) without SO_REUSEADDR: reliably catches *:port, 127.0.0.1:port, and LAN-IP listeners!
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(port).bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_ANY.bigEndian)
        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return res == 0
    }

    private static func isUdpPortAvailable(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(port).bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_ANY.bigEndian)
        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return res == 0
    }
}
