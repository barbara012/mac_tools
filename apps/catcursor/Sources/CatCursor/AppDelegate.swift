import Cocoa
import Combine
import ServiceManagement
import SwiftUI

// A background menu bar app otherwise gets success even while the arrow stays visible.
func enableBackgroundCursor() -> Bool {
    let handle = dlopen(nil, 0)
    guard let get = dlsym(handle, "CGSMainConnectionID"),
          let set = dlsym(handle, "CGSSetConnectionProperty")
    else { return false }
    let id = unsafeBitCast(get, to: (@convention(c) () -> Int32).self)()
    let property = unsafeBitCast(
        set,
        to: (@convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32).self
    )
    return property(id, id, "SetsCursorInBackground" as CFString, kCFBooleanTrue) == 0
}

// Inspect only the sender of mouse input. A running remote application by
// itself is not evidence that a person is controlling this Mac.
struct RemoteInput {
    private var lastPID: pid_t = -1
    private var lastName = ""
    private var remoteSender = false
    private(set) var awaitingInput = true
    private var lastRemote = -Double.infinity
    private var uuOverlay = false
    private(set) var active = false

    static func isRemote(_ name: String) -> Bool {
        let source = name.lowercased()
        let names = [
            "uuremoteserver", "uuremoteservice", "uuremote", "sunlogin", "rustdesk",
            "todesk", "teamviewer", "anydesk", "screensharingd", "screensharingagent",
            "ardagent", "remoting_host", "parsecd", "splashtop", "srserver", "jumpdesktopconnect"
        ]
        return names.contains { source.hasPrefix($0) }
    }

    mutating func inspect(_ event: NSEvent) {
        guard let cg = event.cgEvent else { return }
        let pid = pid_t(truncatingIfNeeded: cg.getIntegerValueField(.eventSourceUnixProcessID))
        if lastPID != pid {
            lastPID = pid
            lastName = ""
            if pid > 0 {
                var buffer = [CChar](repeating: 0, count: 1024)
                let count = proc_name(pid, &buffer, UInt32(buffer.count))
                if count > 0 {
                    lastName = String(cString: buffer)
                } else {
                    lastName = NSRunningApplication(processIdentifier: pid)?.executableURL?.lastPathComponent ?? ""
                }
            }
            remoteSender = pid > 0 && Self.isRemote(lastName)
        }
        let hardware =
            !remoteSender && (active || awaitingInput)
            && (pid == 0 || lastName == "WindowServer"
                || CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .mouseMoved) < 0.1)
            && (event.type == .mouseMoved || event.type == .leftMouseDragged)
            && (event.deltaX != 0 || event.deltaY != 0)
        input(remote: remoteSender, local: hardware, now: event.timestamp)
    }

    mutating func input(remote: Bool, local: Bool, now: TimeInterval) {
        if remote || local { awaitingInput = false }
        if remote {
            active = true
            lastRemote = now
        } else if local && now - lastRemote > 0.5 {
            active = false
        }
    }

    // UU's host overlay appears on connection, even before the first mouse event.
    // Only react to its rising edge so a physical mouse can take over again.
    mutating func checkUU() {
        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], 0
        ) as? [[String: Any]] else { return }
        let present = windows.contains { w in
            guard w[kCGWindowOwnerName as String] as? String == "UURemoteServer",
                  let level = w[kCGWindowLayer as String] as? Int,
                  level >= Int(CGWindowLevelForKey(.cursorWindow)),
                  let bounds = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let width = bounds["Width"], let height = bounds["Height"]
            else { return false }
            return NSScreen.screens.contains {
                width >= $0.frame.width - 1 && height >= $0.frame.height - 1
            }
        }
        if present && !uuOverlay { active = true }
        uuOverlay = present
    }
}

@MainActor
func makeOverlayPanel(_ rect: NSRect, level: Int) -> NSPanel {
    let panel = NSPanel(
        contentRect: rect,
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.ignoresMouseEvents = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    panel.level = .init(rawValue: Int(CGWindowLevelForKey(.cursorWindow)) + level)
    panel.animationBehavior = .none
    return panel
}

final class LaserView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let red = NSColor(srgbRed: 1, green: 0.045, blue: 0.08, alpha: 1)
        NSGradient(starting: red.withAlphaComponent(0.8), ending: red.withAlphaComponent(0))?
            .draw(in: NSBezierPath(ovalIn: bounds), relativeCenterPosition: .zero)
        NSColor.white.setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 7, dy: 7)).fill()
        red.setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 8.5, dy: 8.5)).fill()
        NSColor.white.withAlphaComponent(0.85).setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 11, dy: 11)).fill()
    }
}

enum PointerMode: String, CaseIterable, Identifiable {
    case laser = "激光红点"
    case system = "系统指针"
    case both = "系统指针和红点"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .laser: return localized("激光红点", "Laser Dot")
        case .system: return localized("系统指针", "System Pointer")
        case .both: return localized("指针 + 红点", "Pointer + Dot")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let updater = MacToolsUpdater(appID: "catcursor", appDisplayName: "CatCursor")

    let defaults = UserDefaults.standard
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let dot = makeOverlayPanel(NSRect(x: 0, y: 0, width: 24, height: 24), level: 0)
    let panel = makeOverlayPanel(NSRect(x: 0, y: 0, width: 300, height: 300), level: -2)
    let ball = makeOverlayPanel(NSRect(x: 0, y: 0, width: 300, height: 300), level: -1)
    let body = Drawing(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
    let wool = Drawing(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
    let motion = Motion()
    let volume = OutputVolume()
    let sounds = PetSounds()
    var remote = RemoteInput()
    lazy var supported = enableBackgroundCursor()
    let visible = dlsym(dlopen(nil, 0), "CGCursorIsVisible").map {
        unsafeBitCast($0, to: (@convention(c) () -> Bool).self)
    }

    var hidden = false
    var paused = false
    var sleeping = false
    var turning = false
    var dragging = false
    var blocked = false
    var pressOrigin: NSPoint?
    var screen: NSRect?
    var monitors = [Any]()
    var clock: CADisplayLink?
    var sleepTimer: Timer?
    var sessionTimer: Timer?
    var updaterCancellable: AnyCancellable?
    var settings: NSWindow?
    var lastFrame = 0.0
    var statsStart = 0.0
    var worst = 0.0
    var frames = 0
    var lastPosition: NSPoint?
    var activeUntil = 0.0
    var previousTick = 0.0
    var nextUU = 0.0
    var pendingAction: String?
    var pendingScrollX: CGFloat = 0
    var pendingScrollY: CGFloat = 0

    let args = CommandLine.arguments
    var testing: Bool {
        args.contains("--self-test")
            || args.contains("--benchmark-drag")
            || args.contains("--benchmark")
    }
    var runningUnderXCTest: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
    var now: Double { ProcessInfo.processInfo.systemUptime }

    var pet: Pet {
        Pet.all.first { $0.key == defaults.string(forKey: "coat") } ?? Pet.all[0]
    }
    var pointer: PointerMode {
        PointerMode(rawValue: defaults.string(forKey: "pointer") ?? "") ?? .laser
    }
    var lowPower: Bool {
        defaults.bool(forKey: "lowPower") || args.contains("--low-power")
    }
    var keepPointer: Bool {
        pointer != .laser || remote.active || remote.awaitingInput || blocked
    }
    var soundEnabled: Bool {
        defaults.bool(forKey: "sounds") && !testing
    }

    func mouseActivity() {
        activeUntil = now + 0.5
        wake()
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        if !runningUnderXCTest && !testing {
            let bundleId = Bundle.main.bundleIdentifier ?? "com.catcursor.mac"
            let myPid = ProcessInfo.processInfo.processIdentifier
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
                .filter { $0.processIdentifier != myPid }
            if let existing = others.first {
                existing.activate()
                NSApp.terminate(nil)
                return
            }
        }

        defaults.register(defaults: [
            "coat": "black",
            "scale": 0.78,
            "sounds": true,
            "opacity": 1.0,
            "showIcon": true,
            "pointer": defaults.bool(forKey: "keepPointer")
                ? PointerMode.both.rawValue
                : PointerMode.laser.rawValue
        ])

        updateLanguage()
        dot.contentView = LaserView(frame: dot.contentView!.bounds)
        panel.contentView = body
        ball.contentView = wool
        remote.checkUU()

        for window in [panel, dot] {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(visibilityChanged),
                name: NSWindow.didChangeOcclusionStateNotification,
                object: window
            )
        }

        // A separate guard runs even when the display link is asleep or suppressed.
        sessionTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.guardSession()
            }
        }

        let mask: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp,
            .rightMouseDown, .otherMouseDown, .scrollWheel, .rightMouseDragged, .otherMouseDragged
        ]
        if let global = NSEvent.addGlobalMonitorForEvents(
            matching: mask,
            handler: { [weak self] e in
                MainActor.assumeIsolated { self?.event(e) }
            }
        ) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: mask,
            handler: { [weak self] e in
                self?.event(e)
                return e
            }
        ) {
            monitors.append(local)
        }

        volume.silence = { [weak self] in
            MainActor.assumeIsolated { self?.sounds.stop() }
        }
        volume.changed = { [weak self] up in
            MainActor.assumeIsolated {
                guard let self, !self.paused, !self.dragging, !self.testing else { return }
                self.pendingAction = up ? "up" : "down"
                self.mouseActivity()
            }
        }
        volume.start()

        clock = panel.displayLink(target: self, selector: #selector(refresh(_:)))
        clock?.add(to: .main, forMode: .common)
        apply()

        Self.updater.beforeTerminate = { [weak self] in
            self?.restore()
        }
        updaterCancellable = Self.updater.$status
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.menu()
            }

        if !testing && !runningUnderXCTest {
            Self.updater.scheduleAutomaticCheck()
        }
        if !status.isVisible && !testing && !runningUnderXCTest && !openedAtLogin {
            openSettings()
        }
        if args.contains("--self-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.selfTest()
            }
        }
    }

    var openedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
            == keyAELaunchedAsLogInItem
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        screen = nil
        if !paused {
            wake()
            drawFrame()
        }
    }

    func applicationWillTerminate(_ note: Notification) {
        paused = true
        NotificationCenter.default.removeObserver(self)
        sessionTimer?.invalidate()
        updaterCancellable?.cancel()
        clock?.invalidate()
        volume.stop()
        monitors.forEach(NSEvent.removeMonitor)
        restore()
    }

    func guardSession() {
        guard !paused else { return }
        if now >= nextUU {
            nextUU = now + 2
            let before = remote.active
            if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.netease.uuremote").isEmpty {
                remote.checkUU()
            }
            if before != remote.active { menu() }
        }
        visibilityChanged()
        if !testing && sleeping && NSEvent.mouseLocation != lastPosition {
            mouseActivity()
        }
    }

    // Hide the real arrow only while the replacement itself is visible.
    // During a drag the animal is the replacement. Never wait for a new frame
    // to give the pointer back when WindowServer suppresses our windows.
    @objc func visibilityChanged() {
        guard !paused else {
            releaseCursor()
            return
        }
        let replacement = dragging ? panel : dot
        blocked =
            !panel.isVisible
            || !replacement.isVisible
            || !replacement.occlusionState.contains(.visible)
            || !panel.occlusionState.contains(.visible)
        if keepPointer || testing {
            releaseCursor()
            return
        }
        guard supported else { return }
        if hidden && visible?() == true { releaseCursor() }
        if !hidden { hidden = CGDisplayHideCursor(0) == .success }
    }

    func releaseCursor() {
        if hidden {
            CGDisplayShowCursor(0)
            hidden = false
        }
    }

    func configureRate() {
        let cap: Float = lowPower ? 60 : 120
        clock?.preferredFrameRateRange = CAFrameRateRange(
            minimum: min(cap, 60),
            maximum: cap,
            preferred: cap
        )
        clock?.isPaused = paused || sleeping
        statsStart = 0
        frames = 0
        worst = 0
    }

    func sleep() {
        guard !sleeping, !paused else { return }
        sleeping = true
        configureRate()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.drawFrame() }
        }
        sleepTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func wake() {
        guard sleeping else { return }
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleeping = false
        configureRate()
    }

    func apply() {
        status.isVisible = defaults.bool(forKey: "showIcon")
        panel.alphaValue = min(1, max(0.1, defaults.double(forKey: "opacity")))
        if !soundEnabled { sounds.stop() }
        configureRate()
        if !paused {
            wake()
            drawFrame()
        }
        menu()
    }

    @objc func toggle() {
        paused.toggle()
        if paused {
            restore()
        } else {
            remote.checkUU()
            apply()
        }
        menu()
        refreshSettings()
    }

    func restore() {
        releaseCursor()
        wake()
        clock?.isPaused = true
        sounds.stop()
        turning = false
        screen = nil
        dragging = false
        pressOrigin = nil
        pendingAction = nil
        pendingScrollX = 0
        pendingScrollY = 0
        panel.orderOut(nil)
        dot.orderOut(nil)
        ball.orderOut(nil)
        motion.reset()
    }

    @objc func checkForUpdates() {
        Self.updater.checkForUpdates(manual: true, openWindow: true)
    }

    @objc func quit() {
        NSApp.terminate(nil)
    }

    func event(_ e: NSEvent) {
        guard !paused, !testing else { return }
        let before = remote.active
        remote.inspect(e)
        if before != remote.active { menu() }
        if keepPointer { releaseCursor() }
        mouseActivity()
        // Never run synchronous JS + CoreGraphics rendering inside NSEvent monitors:
        // coalesce input into the CADisplayLink vsync loop so scrolling in our own
        // Settings window (and other apps) stays locked at native display refresh rate.
        switch e.type {
        case .scrollWheel:
            pendingScrollX += e.scrollingDeltaX
            pendingScrollY += -e.scrollingDeltaY
        case .leftMouseDown:
            pendingAction = e.modifierFlags.contains(.control) ? "right" : "left"
        case .rightMouseDown:
            pendingAction = "right"
        case .otherMouseDown:
            pendingAction = "both"
        case .leftMouseUp:
            break
        default:
            if !dragging && pointer != .system {
                moveDot(NSEvent.mouseLocation)
            }
        }
    }

    @objc func refresh(_ link: CADisplayLink) {
        guard !paused, !sleeping else { return }
        if lowPower && now - lastFrame < 1.0 / 60 - 0.002 { return }
        if args.contains("--benchmark-drag") {
            let t = link.timestamp
            drawFrame(
                testPoint: NSPoint(x: 650 + 220 * sin(t * 3), y: 480 + 100 * cos(t * 2)),
                testLeft: true
            )
            return
        }
        let action: String
        let dx: CGFloat
        let dy: CGFloat
        if let queued = pendingAction {
            action = queued
            pendingAction = nil
            dx = 0
            dy = 0
        } else if pendingScrollX != 0 || pendingScrollY != 0 {
            action = "scroll"
            dx = pendingScrollX
            dy = pendingScrollY
            pendingScrollX = 0
            pendingScrollY = 0
        } else {
            action = ""
            dx = 0
            dy = 0
        }
        drawFrame(action, dx, dy)
    }

    func moveDot(_ p: NSPoint) {
        dot.setFrameOrigin(NSPoint(x: p.x - 12, y: p.y - 12))
    }

    func show(_ commands: [Double], in view: Drawing, on window: NSPanel, screen: NSRect) {
        guard commands.count > 5 else {
            if window.isVisible { window.orderOut(nil) }
            return
        }
        let point = NSPoint(x: screen.minX + commands[1] - 150, y: screen.maxY - commands[2] - 110)
        if point != window.frame.origin { window.setFrameOrigin(point) }
        view.commands = commands
        view.needsDisplay = true
        if !window.isVisible { window.orderFrontRegardless() }
    }

    func drawFrame(
        _ action: String = "",
        _ dx: CGFloat = 0,
        _ dy: CGFloat = 0,
        testPoint: NSPoint? = nil,
        testLeft: Bool? = nil
    ) {
        guard !paused else { return }
        let p = testPoint ?? (testing ? NSPoint(x: 450, y: 400) : NSEvent.mouseLocation)
        guard let frame = NSScreen.screens.first(where: { $0.frame.contains(p) })?.frame
                ?? screen
                ?? NSScreen.main?.frame
        else { return }

        let t = now
        let dt = min(sleeping ? 0.15 : 0.05, max(0.001, t - lastFrame))
        lastFrame = t
        lastPosition = p
        if screen != frame {
            screen = frame
            motion.reset()
            sounds.stop()
            turning = false
        }

        let wasDragging = dragging
        let prevPanelVisible = panel.isVisible
        let prevDotVisible = dot.isVisible
        if testLeft ?? (!testing && NSEvent.pressedMouseButtons & 1 != 0) {
            if let start = pressOrigin {
                if hypot(p.x - start.x, p.y - start.y) >= 3 { dragging = true }
            } else {
                pressOrigin = p
            }
        } else {
            dragging = false
            pressOrigin = nil
        }

        if dragging || pointer == .system {
            if dot.isVisible { dot.orderOut(nil) }
        } else {
            moveDot(p)
            if !dot.isVisible { dot.orderFrontRegardless() }
        }

        let command = dragging ? "drag" : (wasDragging ? "drop" : action)
        let animal = pet
        do {
            let (a, b) = try motion.next([
                t * 1000, dt, p.x - frame.minX, frame.maxY - p.y, frame.width, frame.height,
                animal.key, defaults.double(forKey: "scale"), command, dx, dy
            ])
            show(a, in: body, on: panel, screen: frame)
            show(b, in: wool, on: ball, screen: frame)
            if panel.isVisible != prevPanelVisible
                || dot.isVisible != prevDotVisible
                || dragging != wasDragging {
                visibilityChanged()
            }
            if turning != (a[4] == 1) {
                turning = a[4] == 1
                if turning && soundEnabled && volume.audible {
                    sounds.turn(animal)
                } else {
                    sounds.endTurn()
                }
            }
            if soundEnabled && volume.audible && (command == "up" || command == "down") {
                sounds.call(animal, up: command == "up")
            }
            if a[3] == 1 && t >= activeUntil { sleep() } else { wake() }
            stats(t)
        } catch {
            paused = true
            restore()
            menu()
            status.button?.toolTip = error.localizedDescription
            if testing {
                print(error.localizedDescription)
                exit(1)
            }
        }
    }

    func stats(_ t: Double) {
        if statsStart == 0 {
            statsStart = t
            previousTick = t
            return
        }
        frames += 1
        worst = max(worst, t - previousTick)
        previousTick = t
        if t - statsStart >= 3 {
            let report = String(
                format: localized("%.1f FPS · 最长帧间隔 %.1f ms", "%.1f FPS · Longest frame %.1f ms"),
                Double(frames) / (t - statsStart),
                worst * 1000
            )
            status.button?.toolTip = report
            if args.contains("--benchmark-drag") || args.contains("--benchmark") {
                print(report)
                quit()
            }
            statsStart = t
            frames = 0
            worst = 0
        }
    }
}
