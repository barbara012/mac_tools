import AppKit
import Foundation
import Observation
import ServiceManagement
import SnapTransCore

struct EngineResultState: Identifiable, Equatable {
    let id: String // provider.id
    var providerName: String
    var badgeText: String
    var modelLabel: String
    var outputText: String = ""
    var isStreaming: Bool = false
    var errorMessage: String? = nil
    var elapsedSec: Double? = nil
    var usedVisionDirect: Bool = false
}

@MainActor
@Observable
final class AppState {
    let store: ConfigStore
    let engine = TranslationEngine()
    let hotkeys = HotkeyManager()
    let speech = SpeechService()
    let updater = MacToolsUpdater(appID: "snaptrans", appDisplayName: "SnapTrans")

    var config: AppConfig

    // Active floating popup session state
    var sourceText: String = ""
    var triggerSource: TriggerSource = .manual
    var capturedJPEGData: Data? = nil
    var capturedThumbnail: NSImage? = nil
    var sourceLanguageOverride: LanguageCode = .auto
    var detectedSourceLanguage: LanguageCode = .auto
    var selectedTargetLanguage: LanguageCode = .zhHans
    var isTargetLanguageLocked: Bool = false
    var isOCRRunning: Bool = false
    var ocrElapsedMs: Int? = nil
    var needsAccessibilityHint: Bool = false
    var isPinned: Bool = false
    var isSpeaking: Bool = false
    var engineResults: [EngineResultState] = []
    var toastMessage: String? = nil

    // Callbacks wired by AppDelegate
    var onShowPopupNearCursor: (() -> Void)?
    var onDismissPopup: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    private var activeTasks: [Task<Void, Never>] = []
    private var isCapturingScreenshot = false
    private var toastTask: Task<Void, Never>?
    private var translationGeneration: UInt64 = 0

    init() {
        let store = ConfigStore()
        self.store = store
        var loaded = store.load()
        if #available(macOS 13.0, *) {
            loaded.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
        self.config = loaded
        self.sourceLanguageOverride = loaded.sourceLanguage
        self.detectedSourceLanguage = loaded.sourceLanguage
        self.selectedTargetLanguage = loaded.primaryTargetLanguage

        speech.onStateChange = { [weak self] speaking in
            self?.isSpeaking = speaking
        }

        hotkeys.start { [weak self] action in
            guard let self else { return }
            switch action {
            case .screenshot: self.triggerScreenshotTranslate()
            case .selection: self.triggerSelectionTranslate()
            case .clipboard: self.triggerClipboardTranslate()
            }
        }
        applyHotkeys()
        updater.beforeTerminate = { [weak self] in
            self?.hotkeys.unregisterAll()
            self?.cancelActiveTranslations()
        }
        updater.scheduleAutomaticCheck()
    }

    var activePrompt: PromptPreset {
        config.prompts.first(where: { $0.id == config.activePromptId }) ?? config.prompts[0]
    }

    /// Configured & enabled providers in order. Falls back to the first configured provider if none are toggled on.
    var activeProviders: [ProviderConfig] {
        let enabledConfigured = config.providers.filter { $0.enabled && $0.isConfigured }
        if !enabledConfigured.isEmpty { return enabledConfigured }
        if let firstConfigured = config.providers.first(where: { $0.isConfigured }) {
            return [firstConfigured]
        }
        return Array(config.providers.prefix(1))
    }

    var hasAnyVisionProvider: Bool {
        activeProviders.contains { $0.supportsVision && $0.kind.supportsVision }
    }

    func applyHotkeys() {
        hotkeys.apply(
            screenshot: config.screenshotHotkey,
            selection: config.selectionHotkey,
            clipboard: config.clipboardHotkey
        )
    }

    func saveConfig() {
        store.save(config)
        applyHotkeys()
        updater.beforeTerminate = { [weak self] in
            self?.hotkeys.unregisterAll()
            self?.cancelActiveTranslations()
        }
        updater.scheduleAutomaticCheck()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                config.launchAtLogin = enabled
                store.save(config)
            } catch {
                showToast("开机自启动设置失败：\(error.localizedDescription)")
            }
        }
    }

    // MARK: - Core Workflows: 1. Screenshot Translate & 2. Copy/Selection Translate

    func triggerScreenshotTranslate() {
        guard !isCapturingScreenshot else { return }
        isCapturingScreenshot = true
        speech.stop()

        Task {
            defer { isCapturingScreenshot = false }
            guard let shot = await ScreenshotService.captureInteractive() else {
                return // User cancelled with Esc
            }

            cancelActiveTranslations()
            capturedJPEGData = shot.jpegData
            capturedThumbnail = NSImage(data: shot.jpegData)
            needsAccessibilityHint = false
            ocrElapsedMs = nil

            let useDirectVision = (config.screenshotMode == .multimodalDirect) && hasAnyVisionProvider
            sourceLanguageOverride = config.sourceLanguage
            isTargetLanguageLocked = false
            if useDirectVision {
                triggerSource = .screenshotVision
                sourceText = ""
                detectedSourceLanguage = config.sourceLanguage
                selectedTargetLanguage = config.primaryTargetLanguage
                isOCRRunning = false
                onShowPopupNearCursor?()
                runTranslation(forceVisionDirect: true)
            } else {
                triggerSource = .screenshotOCR
                sourceText = ""
                isOCRRunning = true
                engineResults = []
                onShowPopupNearCursor?()

                let t0 = ContinuousClock.now
                do {
                    let recognized = try await ScreenshotService.recognizeText(from: shot.jpegData)
                    let dur = t0.duration(to: .now)
                    let ms = max(1, Int(dur.components.seconds * 1000) + Int(dur.components.attoseconds / 1_000_000_000_000_000))
                    isOCRRunning = false
                    ocrElapsedMs = ms

                    if recognized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if hasAnyVisionProvider {
                            triggerSource = .screenshotVision
                            showToast("OCR 未识别到文字，已自动切换识图直译")
                            runTranslation(forceVisionDirect: true)
                        } else {
                            engineResults = [
                                EngineResultState(
                                    id: "ocr-empty",
                                    providerName: "Apple Vision OCR",
                                    badgeText: "OCR",
                                    modelLabel: "\(ms)ms",
                                    errorMessage: "截图区域未识别到文字（可配置支持多模态的 LLM 直接识图翻译）"
                                )
                            ]
                        }
                        return
                    }

                    sourceText = recognized
                    resolveLanguagesForCurrentText()
                    runTranslation(forceVisionDirect: false)
                } catch {
                    isOCRRunning = false
                    engineResults = [
                        EngineResultState(
                            id: "ocr-err",
                            providerName: "Apple Vision OCR",
                            badgeText: "OCR",
                            modelLabel: "Vision",
                            errorMessage: "OCR 识别失败：\(error.localizedDescription)"
                        )
                    ]
                }
            }
        }
    }

    func triggerSelectionTranslate() {
        speech.stop()
        Task {
            let captured = await SelectionCaptureService.captureSelectionOrClipboard()
            presentTextTranslation(
                text: captured.text,
                source: captured.source,
                needsAXHint: captured.needsAccessibilityHint
            )
        }
    }

    func triggerClipboardTranslate() {
        speech.stop()
        let captured = SelectionCaptureService.captureClipboardOnly()
        presentTextTranslation(
            text: captured.text,
            source: .clipboard,
            needsAXHint: false
        )
    }

    func openManualInput() {
        speech.stop()
        cancelActiveTranslations()
        capturedJPEGData = nil
        capturedThumbnail = nil
        ocrElapsedMs = nil
        isOCRRunning = false
        triggerSource = .manual
        needsAccessibilityHint = false
        sourceLanguageOverride = config.sourceLanguage
        isTargetLanguageLocked = false
        if sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            detectedSourceLanguage = config.sourceLanguage
            selectedTargetLanguage = config.primaryTargetLanguage
        } else {
            resolveLanguagesForCurrentText()
        }
        onShowPopupNearCursor?()
    }

    private func presentTextTranslation(text: String, source: TriggerSource, needsAXHint: Bool) {
        cancelActiveTranslations()
        capturedJPEGData = nil
        capturedThumbnail = nil
        ocrElapsedMs = nil
        isOCRRunning = false
        triggerSource = source
        needsAccessibilityHint = needsAXHint
        sourceLanguageOverride = config.sourceLanguage
        isTargetLanguageLocked = false
        sourceText = text

        onShowPopupNearCursor?()

        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            engineResults = []
            return
        }
        resolveLanguagesForCurrentText()
        runTranslation(forceVisionDirect: false)
    }

    private func resolveLanguagesForCurrentText() {
        let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            detectedSourceLanguage = sourceLanguageOverride
            if !isTargetLanguageLocked {
                selectedTargetLanguage = config.primaryTargetLanguage
            }
            return
        }
        let (detected, autoTarget) = LanguageDetector.resolveTarget(
            for: trimmed,
            sourcePreference: sourceLanguageOverride,
            primaryTarget: config.primaryTargetLanguage,
            secondaryTarget: config.secondaryTargetLanguage
        )
        detectedSourceLanguage = detected
        if !isTargetLanguageLocked {
            selectedTargetLanguage = autoTarget
        }
    }

    // MARK: - Streaming Translation Execution

    func retranslate(forceVisionDirect: Bool = false) {
        if forceVisionDirect {
            guard capturedJPEGData != nil else { return }
            triggerSource = .screenshotVision
        } else {
            resolveLanguagesForCurrentText()
        }
        runTranslation(forceVisionDirect: forceVisionDirect)
    }

    func selectPrompt(_ id: String) {
        guard config.activePromptId != id else { return }
        config.activePromptId = id
        store.save(config)
        if !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || capturedJPEGData != nil {
            runTranslation(forceVisionDirect: triggerSource == .screenshotVision)
        }
    }

    func setSourceLanguage(_ lang: LanguageCode) {
        guard sourceLanguageOverride != lang else { return }
        sourceLanguageOverride = lang
        if lang == .auto {
            resolveLanguagesForCurrentText()
        } else {
            detectedSourceLanguage = lang
            if !isTargetLanguageLocked {
                let sameAsPrimary = (lang == config.primaryTargetLanguage)
                    || (lang == .zhHant && config.primaryTargetLanguage == .zhHans)
                selectedTargetLanguage = sameAsPrimary ? config.secondaryTargetLanguage : config.primaryTargetLanguage
            }
        }
        if !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || capturedJPEGData != nil {
            runTranslation(forceVisionDirect: triggerSource == .screenshotVision)
        }
    }

    func setTargetLanguage(_ lang: LanguageCode) {
        if lang == .auto {
            isTargetLanguageLocked = false
            resolveLanguagesForCurrentText()
        } else {
            isTargetLanguageLocked = true
            selectedTargetLanguage = lang
        }
        if !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || capturedJPEGData != nil {
            runTranslation(forceVisionDirect: triggerSource == .screenshotVision)
        }
    }

    func swapLanguages() {
        let currentSource: LanguageCode
        if sourceLanguageOverride != .auto {
            currentSource = sourceLanguageOverride
        } else if detectedSourceLanguage != .auto {
            currentSource = detectedSourceLanguage
        } else {
            currentSource = (selectedTargetLanguage == config.primaryTargetLanguage)
                ? config.secondaryTargetLanguage
                : config.primaryTargetLanguage
        }

        let currentTarget = selectedTargetLanguage
        let newSource = currentTarget
        let newTarget = (currentSource == currentTarget)
            ? (currentTarget == config.primaryTargetLanguage ? config.secondaryTargetLanguage : config.primaryTargetLanguage)
            : currentSource

        sourceLanguageOverride = newSource
        detectedSourceLanguage = newSource
        selectedTargetLanguage = newTarget
        isTargetLanguageLocked = true

        if !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || capturedJPEGData != nil {
            runTranslation(forceVisionDirect: triggerSource == .screenshotVision)
        }
    }

    func runTranslation(forceVisionDirect: Bool = false) {
        cancelActiveTranslations()
        translationGeneration &+= 1
        let gen = translationGeneration

        let providersToRun: [ProviderConfig]
        if forceVisionDirect {
            let visionCapable = activeProviders.filter { $0.supportsVision && $0.kind.supportsVision }
            providersToRun = visionCapable.isEmpty ? activeProviders : visionCapable
        } else {
            providersToRun = activeProviders
        }

        let promptTemplate = activePrompt.systemPrompt
        let request = TranslationRequest(
            text: sourceText,
            imageJPEGData: forceVisionDirect ? capturedJPEGData : nil,
            sourceLanguage: detectedSourceLanguage,
            targetLanguage: selectedTargetLanguage,
            systemPrompt: promptTemplate
        )

        engineResults = providersToRun.map { p in
            EngineResultState(
                id: p.id,
                providerName: p.name,
                badgeText: p.kind.badgeText,
                modelLabel: p.model.isEmpty ? p.kind.displayName : p.model,
                outputText: "",
                isStreaming: true,
                errorMessage: nil,
                elapsedSec: nil,
                usedVisionDirect: forceVisionDirect && p.supportsVision
            )
        }

        for (orderIndex, provider) in providersToRun.enumerated() {
            let task = Task { [weak self] in
                guard let self else { return }
                let t0 = ContinuousClock.now
                var pending = ""
                var lastFlush = ContinuousClock.now

                do {
                    for try await token in self.engine.streamTranslate(provider: provider, request: request) {
                        guard !Task.isCancelled, self.translationGeneration == gen else { return }
                        pending += token
                        // Batch UI flushes at ~30ms to maintain locked 120fps even at 200+ tokens/sec
                        if pending.count >= 12 || lastFlush.duration(to: .now) >= .milliseconds(30) {
                            let chunk = pending
                            pending = ""
                            lastFlush = .now
                            self.appendToken(chunk, forProviderId: provider.id)
                        }
                    }
                    guard !Task.isCancelled, self.translationGeneration == gen else { return }
                    if !pending.isEmpty {
                        self.appendToken(pending, forProviderId: provider.id)
                    }
                    let dur = t0.duration(to: .now)
                    let sec = Double(dur.components.seconds) + Double(dur.components.attoseconds) / 1e18
                    self.finishEngine(providerId: provider.id, elapsedSec: sec, error: nil)

                    if orderIndex == 0 && self.config.autoCopyResult,
                       let firstText = self.engineResults.first(where: { $0.id == provider.id })?.outputText,
                       !firstText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.copyText(firstText, silent: true)
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard self.translationGeneration == gen else { return }
                    let dur = t0.duration(to: .now)
                    let sec = Double(dur.components.seconds) + Double(dur.components.attoseconds) / 1e18
                    self.finishEngine(providerId: provider.id, elapsedSec: sec, error: error.localizedDescription)
                }
            }
            activeTasks.append(task)
        }
    }

    private func appendToken(_ chunk: String, forProviderId id: String) {
        if let idx = engineResults.firstIndex(where: { $0.id == id }) {
            engineResults[idx].outputText += chunk
        }
    }

    private func finishEngine(providerId id: String, elapsedSec: Double, error: String?) {
        if let idx = engineResults.firstIndex(where: { $0.id == id }) {
            engineResults[idx].isStreaming = false
            engineResults[idx].elapsedSec = elapsedSec
            if let error {
                engineResults[idx].errorMessage = error
            }
        }
    }

    func cancelActiveTranslations() {
        for t in activeTasks { t.cancel() }
        activeTasks.removeAll()
    }

    func clearEphemeralMediaOnDismiss() {
        cancelActiveTranslations()
        speech.stop()
        capturedJPEGData = nil
        capturedThumbnail = nil
    }

    // MARK: - Actions & Utilities

    func copyText(_ text: String, silent: Bool = false) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(clean, forType: .string)
        if !silent { showToast("已复制到剪贴板") }
    }

    func copyPrimaryResult() {
        if let first = engineResults.first(where: { !$0.outputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            copyText(first.outputText)
        }
    }

    func showToast(_ message: String) {
        toastMessage = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.0))
            if !Task.isCancelled {
                toastMessage = nil
            }
        }
    }
}
