import CoreGraphics
import Foundation
import XCTest
@testable import SnapTransCore

final class SnapTransCoreTests: XCTestCase {
    func testOCRTextMergerMergesWrappedProseAndPreservesLists() {
        let blocks: [OCRTextBlock] = [
            // Wrapped English prose across 2 lines (with hyphen wrap!)
            OCRTextBlock(text: "High perform-", boundingBox: CGRect(x: 0.05, y: 0.80, width: 0.88, height: 0.05)),
            OCRTextBlock(text: "ance macOS translator.", boundingBox: CGRect(x: 0.05, y: 0.73, width: 0.55, height: 0.05)),
            // Bullet list should stay on separate lines
            OCRTextBlock(text: "- Fast Apple Vision OCR", boundingBox: CGRect(x: 0.05, y: 0.62, width: 0.50, height: 0.05)),
            OCRTextBlock(text: "- Streaming LLM output", boundingBox: CGRect(x: 0.05, y: 0.55, width: 0.50, height: 0.05))
        ]

        let merged = OCRTextMerger.merge(blocks)
        XCTAssertEqual(
            merged,
            "High performance macOS translator.\n- Fast Apple Vision OCR\n- Streaming LLM output"
        )

        // Chinese wrapped paragraph joins WITHOUT spurious spaces between CJK characters
        let zhBlocks: [OCRTextBlock] = [
            OCRTextBlock(text: "这是一个原生的截屏翻", boundingBox: CGRect(x: 0.05, y: 0.80, width: 0.88, height: 0.06)),
            OCRTextBlock(text: "译效率工具。", boundingBox: CGRect(x: 0.05, y: 0.72, width: 0.40, height: 0.06))
        ]
        XCTAssertEqual(OCRTextMerger.merge(zhBlocks), "这是一个原生的截屏翻译效率工具。")
    }

    func testSSEParserAcrossOpenAIClaudeAndGemini() {
        // OpenAI delta & [DONE]
        let oaLine = #"data: {"choices":[{"delta":{"content":"你好"},"finish_reason":null}]}"#
        XCTAssertEqual(SSEParser.parseLine(oaLine, kind: .openAICompatible), .token("你好"))
        XCTAssertEqual(SSEParser.parseLine("data: [DONE]", kind: .openAICompatible), .done)

        // Anthropic Claude content_block_delta & message_stop
        let claudeLine = #"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"World"}}"#
        XCTAssertEqual(SSEParser.parseLine(claudeLine, kind: .anthropic), .token("World"))
        XCTAssertEqual(SSEParser.parseLine(#"data: {"type":"message_stop"}"#, kind: .anthropic), .done)

        // Google Gemini skipping thought parts
        let gemThought = #"data: {"candidates":[{"content":{"parts":[{"text":"internal reasoning","thought":true}]}}]}"#
        let gemText = #"data: {"candidates":[{"content":{"parts":[{"text":"翻译结果"}]}}]}"#
        XCTAssertEqual(SSEParser.parseLine(gemThought, kind: .gemini), .ignore)
        XCTAssertEqual(SSEParser.parseLine(gemText, kind: .gemini), .token("翻译结果"))

        // Error extraction
        let errJson = Data(#"{"error":{"message":"Invalid API key"}}"#.utf8)
        XCTAssertEqual(SSEParser.extractErrorMessage(from: errJson, statusCode: 401), "HTTP 401: Invalid API key")
    }

    func testReasoningTagStripperHandlesChunkBoundaries() {
        var stripper = ReasoningTagStripper()
        let c1 = stripper.feed("<thi")
        let c2 = stripper.feed("nk>Let me think about this")
        let c3 = stripper.feed(" carefully.</thi")
        let c4 = stripper.feed("nk>\n\nHello world")
        let tail = stripper.flush()
        XCTAssertEqual(c1 + c2 + c3 + c4 + tail, "Hello world")
    }

    func testLanguageDetectionAndSmartAutoTarget() {
        let zh = LanguageDetector.resolveTarget(
            for: "这是一个用于 macOS 的原生截图翻译工具",
            sourcePreference: .auto,
            primaryTarget: .zhHans,
            secondaryTarget: .en
        )
        XCTAssertEqual(zh.detectedSource, .zhHans)
        XCTAssertEqual(zh.resolvedTarget, .en)

        // Single Chinese character & short mixed-digit phrase should still detect Chinese -> English
        let singleZh = LanguageDetector.resolveTarget(
            for: "准",
            sourcePreference: .auto,
            primaryTarget: .zhHans,
            secondaryTarget: .en
        )
        XCTAssertEqual(singleZh.detectedSource, .zhHans)
        XCTAssertEqual(singleZh.resolvedTarget, .en)

        let shortZh = LanguageDetector.resolveTarget(
            for: "送了4个雪人",
            sourcePreference: .auto,
            primaryTarget: .zhHans,
            secondaryTarget: .en
        )
        XCTAssertEqual(shortZh.detectedSource, .zhHans)
        XCTAssertEqual(shortZh.resolvedTarget, .en)

        let en = LanguageDetector.resolveTarget(
            for: "Zero-latency streaming screenshot translator built in Swift.",
            sourcePreference: .auto,
            primaryTarget: .zhHans,
            secondaryTarget: .en
        )
        XCTAssertEqual(en.detectedSource, .en)
        XCTAssertEqual(en.resolvedTarget, .zhHans)

        // Explicit source matching primary target should flip to secondary target
        let explicitFlip = LanguageDetector.resolveTarget(
            for: "hello",
            sourcePreference: .zhHans,
            primaryTarget: .zhHans,
            secondaryTarget: .en
        )
        XCTAssertEqual(explicitFlip.detectedSource, .zhHans)
        XCTAssertEqual(explicitFlip.resolvedTarget, .en)

        XCTAssertEqual(LanguageDetector.detect("これはテストです"), .ja)
        XCTAssertEqual(LanguageDetector.detect("안녕하세요 세계"), .ko)
    }

    func testEndpointResolutionAndVisionRequestBuilders() throws {
        XCTAssertEqual(
            TranslationEngine.resolveOpenAIEndpoint("https://api.deepseek.com")?.absoluteString,
            "https://api.deepseek.com/v1/chat/completions"
        )
        XCTAssertEqual(
            TranslationEngine.resolveOpenAIEndpoint("https://api.openai.com/v1/")?.absoluteString,
            "https://api.openai.com/v1/chat/completions"
        )
        XCTAssertEqual(
            TranslationEngine.resolveGeminiEndpoint("https://generativelanguage.googleapis.com/v1beta", model: "gemini-2.5-flash")?.absoluteString,
            "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:streamGenerateContent?alt=sse"
        )

        let geminiProvider = ProviderConfig(
            name: "Gemini",
            kind: .gemini,
            baseURL: "https://generativelanguage.googleapis.com/v1beta",
            apiKey: "test-key",
            model: "gemini-2.5-flash",
            supportsVision: true
        )
        let req = TranslationRequest(
            text: "",
            imageJPEGData: Data([0xFF, 0xD8, 0xFF]),
            sourceLanguage: .auto,
            targetLanguage: .zhHans,
            systemPrompt: "Translate into {{target_lang}}"
        )
        let urlReq = try TranslationEngine.buildGeminiURLRequest(provider: geminiProvider, request: req)
        XCTAssertEqual(urlReq.value(forHTTPHeaderField: "x-goog-api-key"), "test-key")
        XCTAssertTrue(String(data: urlReq.httpBody ?? Data(), encoding: .utf8)?.contains("inlineData") == true)
    }

    func testConfigStoreRoundTripAndCliPluginStreaming() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("SnapTransTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store1 = ConfigStore(baseDir: tmp)
        var cfg = store1.load()
        cfg.autoCopyResult = true
        cfg.screenshotMode = .multimodalDirect
        store1.save(cfg)

        let store2 = ConfigStore(baseDir: tmp)
        let reloaded = store2.load()
        XCTAssertTrue(reloaded.autoCopyResult)
        XCTAssertEqual(reloaded.screenshotMode, .multimodalDirect)

        // Verify local CLI plugin streaming & environment variables
        let engine = TranslationEngine()
        let cliProvider = ProviderConfig(
            name: "Echo CLI",
            kind: .cliScript,
            customCommand: "printf '[%s] ' \"$SNAPTRANS_TARGET_LANG\"; cat"
        )
        let req = TranslationRequest(
            text: "hello world",
            sourceLanguage: .en,
            targetLanguage: .zhHans,
            systemPrompt: "Translate"
        )
        var out = ""
        for try await chunk in engine.streamTranslate(provider: cliProvider, request: req) {
            out += chunk
        }
        XCTAssertEqual(out, "[zh-Hans] hello world")
    }
}
