import Foundation

public enum TranslationError: LocalizedError, Sendable {
    case invalidConfiguration(String)
    case networkError(String)
    case apiError(String)
    case emptyInput
    case visionUnsupported(String)

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let m): return m
        case .networkError(let m): return m
        case .apiError(let m): return m
        case .emptyInput: return "没有可翻译的内容"
        case .visionUnsupported(let m): return m
        }
    }
}

public final class TranslationEngine: @unchecked Sendable {
    private let session: URLSession

    public init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 120
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        // Automatically inherits macOS system proxy (works seamlessly with 冰美式 / TUN)
        self.session = URLSession(configuration: cfg)
    }

    public static func renderSystemPrompt(_ template: String, source: LanguageCode, target: LanguageCode) -> String {
        template
            .replacingOccurrences(of: "{{source_lang}}", with: source.promptName)
            .replacingOccurrences(of: "{{target_lang}}", with: target.promptName)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func resolveOpenAIEndpoint(_ rawBase: String) -> URL? {
        var s = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        guard !s.isEmpty else { return nil }
        if s.hasSuffix("/chat/completions") {
            return URL(string: s)
        }
        if s.hasSuffix("/v1") || s.range(of: #"/v\d+$"#, options: .regularExpression) != nil {
            return URL(string: "\(s)/chat/completions")
        }
        return URL(string: "\(s)/v1/chat/completions")
    }

    public static func resolveAnthropicEndpoint(_ rawBase: String) -> URL? {
        var s = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { s = "https://api.anthropic.com/v1" }
        while s.hasSuffix("/") { s.removeLast() }
        if s.hasSuffix("/messages") { return URL(string: s) }
        if s.hasSuffix("/v1") { return URL(string: "\(s)/messages") }
        return URL(string: "\(s)/v1/messages")
    }

    public static func resolveGeminiEndpoint(_ rawBase: String, model: String) -> URL? {
        var s = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { s = "https://generativelanguage.googleapis.com/v1beta" }
        while s.hasSuffix("/") { s.removeLast() }
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "models/", with: "")
        guard !cleanModel.isEmpty else { return nil }
        return URL(string: "\(s)/models/\(cleanModel):streamGenerateContent?alt=sse")
    }

    public func streamTranslate(
        provider: ProviderConfig,
        request: TranslationRequest
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    switch provider.kind {
                    case .openAICompatible:
                        try await self.streamOpenAICompatible(provider: provider, request: request, continuation: continuation)
                    case .anthropic:
                        try await self.streamAnthropic(provider: provider, request: request, continuation: continuation)
                    case .gemini:
                        try await self.streamGemini(provider: provider, request: request, continuation: continuation)
                    case .cliScript:
                        try await self.streamCLIScript(provider: provider, request: request, continuation: continuation)
                    case .googleFree:
                        try await self.translateGoogleFree(request: request, continuation: continuation)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    public func testConnection(provider: ProviderConfig) async -> (ok: Bool, latencyMs: Int, message: String) {
        let t0 = ContinuousClock.now
        let req = TranslationRequest(
            text: "Hello",
            sourceLanguage: .en,
            targetLanguage: .zhHans,
            systemPrompt: "Translate to {{target_lang}}. Output ONLY the translated word."
        )
        var collected = ""
        do {
            for try await chunk in streamTranslate(provider: provider, request: req) {
                collected += chunk
                if collected.count >= 24 { break }
            }
            let dur = t0.duration(to: .now)
            let ms = max(1, Int(dur.components.seconds * 1000) + Int(dur.components.attoseconds / 1_000_000_000_000_000))
            let preview = collected.trimmingCharacters(in: .whitespacesAndNewlines)
            if preview.isEmpty {
                return (false, ms, "已连接但返回空内容")
            }
            return (true, ms, "连通正常 (\(ms)ms) · \(String(preview.prefix(24)))")
        } catch {
            return (false, 0, error.localizedDescription)
        }
    }

    // MARK: - 1. OpenAI-Compatible SSE Streaming (OpenAI / DeepSeek / Ollama / OpenRouter / Custom)

    public static func buildOpenAIURLRequest(provider: ProviderConfig, request: TranslationRequest) throws -> URLRequest {
        guard let url = resolveOpenAIEndpoint(provider.baseURL) else {
            throw TranslationError.invalidConfiguration("无效的 API Base URL：\(provider.baseURL)")
        }
        let model = provider.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw TranslationError.invalidConfiguration("请先填写模型名称（Model）")
        }
        let sysPrompt = renderSystemPrompt(request.systemPrompt, source: request.sourceLanguage, target: request.targetLanguage)

        var userContent: Any
        if let imgData = request.imageJPEGData {
            guard provider.supportsVision else {
                throw TranslationError.visionUnsupported("\(provider.name) 未开启多模态识图支持")
            }
            let b64 = imgData.base64EncodedString()
            let promptText = request.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Read all text in this screenshot and translate it into \(request.targetLanguage.promptName)."
                : "Translate this screenshot into \(request.targetLanguage.promptName). Extra context:\n\(request.text)"
            userContent = [
                ["type": "text", "text": promptText],
                ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)"]]
            ]
        } else {
            guard !request.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw TranslationError.emptyInput
            }
            userContent = request.text
        }

        let bodyObj: [String: Any] = [
            "model": model,
            "stream": true,
            "temperature": provider.temperature,
            "messages": [
                ["role": "system", "content": sysPrompt],
                ["role": "user", "content": userContent]
            ]
        ]

        var req = URLRequest(url: url, timeoutInterval: 45)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let key = provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        for (k, v) in provider.extraHeaders where !k.isEmpty {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)
        return req
    }

    private func streamOpenAICompatible(
        provider: ProviderConfig,
        request: TranslationRequest,
        continuation: AsyncThrowingStream<String, Error>.Continuation
    ) async throws {
        let req = try Self.buildOpenAIURLRequest(provider: provider, request: request)
        try await consumeSSEStream(urlRequest: req, kind: .openAICompatible, continuation: continuation)
    }

    // MARK: - 2. Anthropic Claude Native SSE Streaming

    public static func buildAnthropicURLRequest(provider: ProviderConfig, request: TranslationRequest) throws -> URLRequest {
        guard let url = resolveAnthropicEndpoint(provider.baseURL) else {
            throw TranslationError.invalidConfiguration("无效的 Anthropic Base URL")
        }
        let key = provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw TranslationError.invalidConfiguration("请先填写 Anthropic API Key")
        }
        let model = provider.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw TranslationError.invalidConfiguration("请先填写 Claude 模型名称")
        }
        let sysPrompt = renderSystemPrompt(request.systemPrompt, source: request.sourceLanguage, target: request.targetLanguage)

        var contentBlocks: [[String: Any]] = []
        if let imgData = request.imageJPEGData {
            guard provider.supportsVision else {
                throw TranslationError.visionUnsupported("\(provider.name) 未开启多模态识图支持")
            }
            contentBlocks.append([
                "type": "image",
                "source": [
                    "type": "base64",
                    "media_type": "image/jpeg",
                    "data": imgData.base64EncodedString()
                ]
            ])
            let instruction = request.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Read all text in this screenshot and translate it into \(request.targetLanguage.promptName)."
                : "Translate this screenshot into \(request.targetLanguage.promptName). Extra context:\n\(request.text)"
            contentBlocks.append(["type": "text", "text": instruction])
        } else {
            guard !request.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw TranslationError.emptyInput
            }
            contentBlocks.append(["type": "text", "text": request.text])
        }

        let bodyObj: [String: Any] = [
            "model": model,
            "max_tokens": 4096,
            "stream": true,
            "temperature": provider.temperature,
            "system": sysPrompt,
            "messages": [
                ["role": "user", "content": contentBlocks]
            ]
        ]

        var req = URLRequest(url: url, timeoutInterval: 45)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        for (k, v) in provider.extraHeaders where !k.isEmpty {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)
        return req
    }

    private func streamAnthropic(
        provider: ProviderConfig,
        request: TranslationRequest,
        continuation: AsyncThrowingStream<String, Error>.Continuation
    ) async throws {
        let req = try Self.buildAnthropicURLRequest(provider: provider, request: request)
        try await consumeSSEStream(urlRequest: req, kind: .anthropic, continuation: continuation)
    }

    // MARK: - 3. Google Gemini Native SSE Streaming

    public static func buildGeminiURLRequest(provider: ProviderConfig, request: TranslationRequest) throws -> URLRequest {
        let key = provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw TranslationError.invalidConfiguration("请先填写 Gemini API Key")
        }
        guard let url = resolveGeminiEndpoint(provider.baseURL, model: provider.model) else {
            throw TranslationError.invalidConfiguration("请先填写有效的 Gemini Base URL 与模型名称")
        }
        let sysPrompt = renderSystemPrompt(request.systemPrompt, source: request.sourceLanguage, target: request.targetLanguage)

        var parts: [[String: Any]] = []
        if let imgData = request.imageJPEGData {
            guard provider.supportsVision else {
                throw TranslationError.visionUnsupported("\(provider.name) 未开启多模态识图支持")
            }
            let instruction = request.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Read all text in this screenshot and translate it into \(request.targetLanguage.promptName)."
                : "Translate this screenshot into \(request.targetLanguage.promptName). Extra context:\n\(request.text)"
            parts.append(["text": instruction])
            parts.append([
                "inlineData": [
                    "mimeType": "image/jpeg",
                    "data": imgData.base64EncodedString()
                ]
            ])
        } else {
            guard !request.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw TranslationError.emptyInput
            }
            parts.append(["text": request.text])
        }

        let bodyObj: [String: Any] = [
            "systemInstruction": ["parts": [["text": sysPrompt]]],
            "contents": [["role": "user", "parts": parts]],
            "generationConfig": ["temperature": provider.temperature]
        ]

        var req = URLRequest(url: url, timeoutInterval: 45)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        for (k, v) in provider.extraHeaders where !k.isEmpty {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)
        return req
    }

    private func streamGemini(
        provider: ProviderConfig,
        request: TranslationRequest,
        continuation: AsyncThrowingStream<String, Error>.Continuation
    ) async throws {
        let req = try Self.buildGeminiURLRequest(provider: provider, request: request)
        try await consumeSSEStream(urlRequest: req, kind: .gemini, continuation: continuation)
    }

    // MARK: - Shared SSE Consumer

    private func consumeSSEStream(
        urlRequest: URLRequest,
        kind: ProviderKind,
        continuation: AsyncThrowingStream<String, Error>.Continuation
    ) async throws {
        let (bytes, response) = try await session.bytes(for: urlRequest)
        guard let http = response as? HTTPURLResponse else {
            throw TranslationError.networkError("无效的服务器响应")
        }

        if !(200..<300).contains(http.statusCode) {
            var errData = Data()
            for try await b in bytes {
                errData.append(b)
                if errData.count >= 8192 { break }
            }
            throw TranslationError.apiError(SSEParser.extractErrorMessage(from: errData, statusCode: http.statusCode))
        }

        // Support non-streaming JSON fallback if a proxy returns application/json instead of text/event-stream
        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if contentType.contains("application/json") && !contentType.contains("event-stream") {
            var fullData = Data()
            for try await b in bytes {
                fullData.append(b)
                if fullData.count >= 2 * 1024 * 1024 { break }
            }
            if let text = String(data: fullData, encoding: .utf8) {
                switch SSEParser.parseLine("data: \(text)", kind: kind) {
                case .token(let tok):
                    continuation.yield(tok)
                case .error(let msg):
                    throw TranslationError.apiError(msg)
                default:
                    break
                }
            }
            return
        }

        var thinkFilter = ReasoningTagStripper()
        for try await line in bytes.lines {
            try Task.checkCancellation()
            switch SSEParser.parseLine(line, kind: kind) {
            case .token(let token):
                let clean = thinkFilter.feed(token)
                if !clean.isEmpty {
                    continuation.yield(clean)
                }
            case .done:
                let tail = thinkFilter.flush()
                if !tail.isEmpty { continuation.yield(tail) }
                return
            case .error(let msg):
                throw TranslationError.apiError(msg)
            case .ignore:
                continue
            }
        }
        let tail = thinkFilter.flush()
        if !tail.isEmpty { continuation.yield(tail) }
    }

    // MARK: - 4. Local CLI / Script Plugin Hook

    private func streamCLIScript(
        provider: ProviderConfig,
        request: TranslationRequest,
        continuation: AsyncThrowingStream<String, Error>.Continuation
    ) async throws {
        let cmd = provider.customCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else {
            throw TranslationError.invalidConfiguration("请先填写 CLI / 脚本命令")
        }

        var tempImgURL: URL?
        if let imgData = request.imageJPEGData {
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("snaptrans_cli_\(UUID().uuidString).jpg")
            try imgData.write(to: tmp, options: .atomic)
            tempImgURL = tmp
        }
        defer {
            if let u = tempImgURL { try? FileManager.default.removeItem(at: u) }
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-lc", cmd]

        var env = ProcessInfo.processInfo.environment
        env["SNAPTRANS_TEXT"] = request.text
        env["SNAPTRANS_SOURCE_LANG"] = request.sourceLanguage.rawValue
        env["SNAPTRANS_TARGET_LANG"] = request.targetLanguage.rawValue
        env["SNAPTRANS_PROMPT"] = Self.renderSystemPrompt(request.systemPrompt, source: request.sourceLanguage, target: request.targetLanguage)
        if let imgPath = tempImgURL?.path {
            env["SNAPTRANS_IMAGE_PATH"] = imgPath
        }
        proc.environment = env

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardInput = stdinPipe
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        try proc.run()
        try? stdoutPipe.fileHandleForWriting.close()
        try? stderrPipe.fileHandleForWriting.close()

        if let data = request.text.data(using: .utf8) {
            try? stdinPipe.fileHandleForWriting.write(contentsOf: data)
        }
        try? stdinPipe.fileHandleForWriting.close()

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    let readHandle = stdoutPipe.fileHandleForReading
                    while true {
                        let chunk = readHandle.availableData
                        if chunk.isEmpty { break }
                        if let str = String(data: chunk, encoding: .utf8), !str.isEmpty {
                            continuation.yield(str)
                        }
                    }
                    let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    try? readHandle.close()
                    try? stderrPipe.fileHandleForReading.close()
                    if proc.terminationStatus == 0 {
                        done.resume()
                    } else {
                        let errMsg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        done.resume(throwing: TranslationError.apiError(errMsg.isEmpty ? "脚本退出码 \(proc.terminationStatus)" : errMsg))
                    }
                }
            }
        } onCancel: {
            if proc.isRunning { proc.terminate() }
        }
    }

    // MARK: - 5. Google Free Zero-Config Fallback

    private func translateGoogleFree(
        request: TranslationRequest,
        continuation: AsyncThrowingStream<String, Error>.Continuation
    ) async throws {
        let text = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            if request.imageJPEGData != nil {
                throw TranslationError.visionUnsupported("Google 免费引擎不支持直接识图，请切换为「极速 OCR」或配置大模型引擎")
            }
            throw TranslationError.emptyInput
        }
        guard var comps = URLComponents(string: "https://translate.googleapis.com/translate_a/single") else {
            throw TranslationError.networkError("无法构造翻译 URL")
        }
        comps.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: request.sourceLanguage.googleCode),
            URLQueryItem(name: "tl", value: request.targetLanguage.googleCode),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: text)
        ]
        guard let url = comps.url else { throw TranslationError.networkError("无效 URL") }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            throw TranslationError.apiError("Google 免费翻译失败 (HTTP \(code))，建议配置大模型引擎")
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
              let sentences = root.first as? [[Any]] else {
            throw TranslationError.apiError("解析翻译响应失败")
        }
        let translated = sentences.compactMap { $0.first as? String }.joined()
        if !translated.isEmpty {
            continuation.yield(translated)
        }
    }
}

/// Strips inline `<think>...</think>` reasoning blocks emitted by local/reasoning LLMs so output stays clean.
public struct ReasoningTagStripper: Sendable {
    private var insideThink = false
    private var buffer = ""
    private var hasEmittedOutput = false

    public init() {}

    public mutating func feed(_ chunk: String) -> String {
        buffer += chunk
        var out = ""

        while !buffer.isEmpty {
            if insideThink {
                if let endRange = buffer.range(of: "</think>") {
                    buffer.removeSubrange(buffer.startIndex..<endRange.upperBound)
                    insideThink = false
                } else {
                    if buffer.count > 8 {
                        buffer.removeFirst(buffer.count - 8)
                    }
                    break
                }
            } else {
                if let startRange = buffer.range(of: "<think>") {
                    out += String(buffer[..<startRange.lowerBound])
                    buffer.removeSubrange(buffer.startIndex..<startRange.upperBound)
                    insideThink = true
                } else if let lastLt = buffer.lastIndex(of: "<") {
                    let tail = String(buffer[lastLt...])
                    if "<think>".hasPrefix(tail) {
                        out += String(buffer[..<lastLt])
                        buffer = tail
                        break
                    }
                    out += buffer
                    buffer = ""
                } else {
                    out += buffer
                    buffer = ""
                }
            }
        }

        if !hasEmittedOutput {
            out = String(out.drop(while: { $0.isWhitespace || $0.isNewline }))
            if !out.isEmpty {
                hasEmittedOutput = true
            }
        }
        return out
    }

    public mutating func flush() -> String {
        defer { buffer = "" }
        guard !insideThink else { return "" }
        var out = buffer
        if !hasEmittedOutput {
            out = String(out.drop(while: { $0.isWhitespace || $0.isNewline }))
            if !out.isEmpty { hasEmittedOutput = true }
        }
        return out
    }
}
