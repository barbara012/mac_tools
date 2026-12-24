import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SnapTransCore
import UniformTypeIdentifiers
import Vision

struct CapturedScreenshot: Sendable {
    let jpegData: Data
    let pixelWidth: Int
    let pixelHeight: Int
}

/// Interactive native macOS screenshot capture + Apple Silicon Neural Engine Vision OCR.
enum ScreenshotService {
    /// Launches native macOS interactive crosshair screenshot (`screencapture -i -x -o`).
    /// Returns `nil` if the user pressed Esc to cancel.
    static func captureInteractive() async -> CapturedScreenshot? {
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("snaptrans_shot_\(UUID().uuidString).png")

        let captured: Bool = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                proc.arguments = ["-i", "-x", "-o", tmpURL.path]
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let exists = FileManager.default.fileExists(atPath: tmpURL.path)
                    continuation.resume(returning: proc.terminationStatus == 0 && exists)
                } catch {
                    continuation.resume(returning: false)
                }
            }
        }

        defer { try? FileManager.default.removeItem(at: tmpURL) }
        guard captured else { return nil }

        return await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(tmpURL as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                return nil
            }
            guard let jpeg = encodeCompactJPEG(cgImage, maxDimension: 1600, quality: 0.84) else {
                return nil
            }
            return CapturedScreenshot(jpegData: jpeg, pixelWidth: cgImage.width, pixelHeight: cgImage.height)
        }.value
    }

    /// Runs high-accuracy Apple Vision OCR on the Apple Silicon Neural Engine and smartly merges paragraphs.
    static func recognizeText(from jpegData: Data) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            guard let src = CGImageSourceCreateWithData(jpegData as CFData, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
                return ""
            }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            request.recognitionLanguages = ["zh-Hans", "en-US", "zh-Hant", "ja-JP", "ko-KR"]

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try handler.perform([request])

            let observations = request.results ?? []
            let blocks: [OCRTextBlock] = observations.compactMap { obs in
                guard let candidate = obs.topCandidates(1).first else { return nil }
                return OCRTextBlock(text: candidate.string, boundingBox: obs.boundingBox)
            }
            return OCRTextMerger.merge(blocks)
        }.value
    }

    private static func encodeCompactJPEG(_ image: CGImage, maxDimension: Int, quality: CGFloat) -> Data? {
        let targetImage: CGImage
        let w = image.width
        let h = image.height
        let longest = max(w, h)

        if longest > maxDimension && longest > 0 {
            let scale = Double(maxDimension) / Double(longest)
            let newW = max(1, Int(Double(w) * scale))
            let newH = max(1, Int(Double(h) * scale))
            if let cs = CGColorSpace(name: CGColorSpace.sRGB),
               let ctx = CGContext(
                   data: nil,
                   width: newW,
                   height: newH,
                   bitsPerComponent: 8,
                   bytesPerRow: 0,
                   space: cs,
                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
               ) {
                ctx.interpolationQuality = .high
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: newW, height: newH))
                targetImage = ctx.makeImage() ?? image
            } else {
                targetImage = image
            }
        } else {
            targetImage = image
        }

        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(dest, targetImage, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}
