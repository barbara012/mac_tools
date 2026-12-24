import Foundation
import NaturalLanguage

public enum LanguageDetector {
    /// Detects the dominant language of the input text using fast script heuristics + Apple NaturalLanguage.
    public static func detect(_ text: String) -> LanguageCode {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .en }

        // Fast script scan avoids NLLanguageRecognizer inaccuracies on short technical snippets / mixed code
        var cjkCount = 0
        var kanaCount = 0
        var hangulCount = 0
        var cyrillicCount = 0
        var latinCount = 0

        for scalar in trimmed.unicodeScalars {
            let v = scalar.value
            if (0x3040...0x30FF).contains(v) || (0x31F0...0x31FF).contains(v) {
                kanaCount += 1
            } else if (0xAC00...0xD7AF).contains(v) || (0x1100...0x11FF).contains(v) {
                hangulCount += 1
            } else if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) {
                cjkCount += 1
            } else if (0x0400...0x04FF).contains(v) {
                cyrillicCount += 1
            } else if (0x0041...0x005A).contains(v) || (0x0061...0x007A).contains(v) {
                latinCount += 1
            }
        }

        if kanaCount >= 2 || (kanaCount > 0 && kanaCount + cjkCount >= latinCount) {
            return .ja
        }
        if hangulCount >= 2 {
            return .ko
        }
        if cyrillicCount >= 3 && cyrillicCount > latinCount {
            return .ru
        }
        // If meaningful Chinese characters exist (>= 20% of alphabetic/CJK characters), classify as Chinese
        let totalMeaningful = cjkCount + latinCount
        if cjkCount > 0 && (cjkCount >= 2 && Double(cjkCount) / Double(max(1, totalMeaningful)) >= 0.2) {
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(trimmed)
            if recognizer.dominantLanguage == .traditionalChinese {
                return .zhHant
            }
            return .zhHans
        }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        switch recognizer.dominantLanguage {
        case .simplifiedChinese: return .zhHans
        case .traditionalChinese: return .zhHant
        case .japanese: return .ja
        case .korean: return .ko
        case .french: return .fr
        case .german: return .de
        case .spanish: return .es
        case .russian: return .ru
        default: return .en
        }
    }

    /// Resolves effective target language when `sourceLanguage == .auto`:
    /// If detected text is already in `primaryTarget`, flips to `secondaryTarget` (e.g. CN <-> EN).
    public static func resolveTarget(
        for text: String,
        sourcePreference: LanguageCode,
        primaryTarget: LanguageCode,
        secondaryTarget: LanguageCode
    ) -> (detectedSource: LanguageCode, resolvedTarget: LanguageCode) {
        let detected = (sourcePreference == .auto) ? detect(text) : sourcePreference
        if sourcePreference == .auto {
            let sameAsPrimary = (detected == primaryTarget)
                || (detected == .zhHant && primaryTarget == .zhHans)
            if sameAsPrimary {
                return (detected, secondaryTarget)
            }
        }
        return (detected, primaryTarget)
    }
}
