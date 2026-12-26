import Foundation

/// Parses and normalizes macOS LaunchServices `StatusLabel` and Dock `AXStatusLabel` badge values.
public enum BadgeLabelFormatter {
    /// Extracts a clean display badge string from a LaunchServices `StatusLabel` entry
    /// (typically `["label": "1"]`, `["label": 1]`, or a direct `String` / `NSNumber`).
    public static func extractFromStatusLabel(_ raw: Any?) -> String? {
        guard let raw else { return nil }
        if let dict = raw as? [String: Any] {
            return normalize(dict["label"])
        }
        return normalize(raw)
    }

    /// Normalizes a raw badge string or number into a crisp sidebar badge (`"1"`..`"99"`, `"99+"`, or `"•"`).
    /// Returns `nil` for empty strings, whitespace, or zero.
    public static func normalize(_ raw: Any?) -> String? {
        guard let raw else { return nil }

        if let num = raw as? NSNumber {
            // Avoid treating CFBoolean as numeric 0/1
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return nil
            }
            let intVal = num.intValue
            guard intVal > 0 else { return nil }
            return intVal > 99 ? "99+" : "\(intVal)"
        }

        guard let text = raw as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Pure integer (e.g. "1", "42", "150", "0")
        if let intVal = Int(trimmed) {
            guard intVal > 0 else { return nil }
            return intVal > 99 ? "99+" : "\(intVal)"
        }

        // Overflow format (e.g. "99+", "999+")
        if trimmed.hasSuffix("+"), let intVal = Int(trimmed.dropLast()) {
            guard intVal > 0 else { return nil }
            return intVal >= 99 ? "99+" : "\(intVal)+"
        }

        // Localized Dock labels such as "3 个新项目" or "12 unread"
        if let digits = leadingDigits(in: trimmed), let intVal = Int(digits) {
            guard intVal > 0 else { return nil }
            return intVal > 99 ? "99+" : "\(intVal)"
        }

        // Non-numeric indicator (dot / bullet / badge marker)
        return "•"
    }

    /// Aggregates per-app badges into a single combined badge for ChatDeck's own Dock tile.
    public static func combinedBadge(from labels: [String]) -> String? {
        var numericSum = 0
        var hasOverflow = false
        var hasDotOnly = false

        for raw in labels {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let num = Int(trimmed) {
                if num > 0 { numericSum += num }
            } else if trimmed.hasSuffix("+"), let num = Int(trimmed.dropLast()) {
                if num > 0 {
                    numericSum += num
                    hasOverflow = true
                }
            } else {
                hasDotOnly = true
            }
        }

        if numericSum > 99 || hasOverflow {
            return "99+"
        } else if numericSum > 0 {
            return "\(numericSum)"
        } else if hasDotOnly {
            return "•"
        } else {
            return nil
        }
    }

    private static func leadingDigits(in text: String) -> String? {
        var digits = ""
        for scalar in text.unicodeScalars {
            if CharacterSet.decimalDigits.contains(scalar) {
                digits.unicodeScalars.append(scalar)
            } else if !digits.isEmpty {
                break
            } else {
                return nil
            }
        }
        return digits.isEmpty ? nil : digits
    }
}
