import CoreGraphics
import Foundation

public struct OCRTextBlock: Sendable, Equatable {
    public var text: String
    /// Normalized Vision bounding box (origin at bottom-left, range 0...1)
    public var boundingBox: CGRect

    public init(text: String, boundingBox: CGRect) {
        self.text = text
        self.boundingBox = boundingBox
    }
}

/// Geometry-aware OCR line merger that reconstructs visual reading order and merges wrapped prose lines
/// into clean paragraphs while preserving code indentation, headings, and bullet lists.
public enum OCRTextMerger {
    public static func merge(_ blocks: [OCRTextBlock]) -> String {
        let clean = blocks
            .map { OCRTextBlock(text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines), boundingBox: $0.boundingBox) }
            .filter { !$0.text.isEmpty }
        guard !clean.isEmpty else { return "" }
        if clean.count == 1 { return clean[0].text }

        // 1. Sort top-to-bottom (higher midY first in Vision bottom-left coords)
        let sortedByY = clean.sorted { $0.boundingBox.midY > $1.boundingBox.midY }

        // 2. Group blocks on the same visual horizontal line (overlapping Y-centers within 55% of line height)
        var rows: [[OCRTextBlock]] = []
        for blk in sortedByY {
            if let lastRow = rows.last, let anchor = lastRow.first {
                let refH = max(0.005, min(anchor.boundingBox.height, blk.boundingBox.height))
                if abs(anchor.boundingBox.midY - blk.boundingBox.midY) <= refH * 0.55 {
                    rows[rows.count - 1].append(blk)
                    continue
                }
            }
            rows.append([blk])
        }

        // 3. Join inline segments left-to-right within each visual row
        struct VisualLine {
            let text: String
            let box: CGRect
        }
        let lines: [VisualLine] = rows.map { row in
            let ordered = row.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
            var combined = ordered[0].text
            var unionBox = ordered[0].boundingBox
            for next in ordered.dropFirst() {
                let gap = next.boundingBox.minX - unionBox.maxX
                if gap > max(unionBox.height * 1.8, 0.04) {
                    combined += "  " + next.text
                } else {
                    combined = smartJoin(combined, next.text)
                }
                unionBox = unionBox.union(next.boundingBox)
            }
            return VisualLine(text: combined, box: unionBox)
        }

        let maxRightEdge = lines.map(\.box.maxX).max() ?? 1.0
        let typicalLineHeight = median(lines.map(\.box.height))

        // 4. Merge wrapped prose lines while keeping headings, bullets, code lines, and paragraph breaks intact
        var output = lines[0].text
        for i in 1..<lines.count {
            let prev = lines[i - 1]
            let curr = lines[i]
            let verticalGap = prev.box.minY - curr.box.maxY
            let lineH = max(0.005, typicalLineHeight)

            let closeVertically = verticalGap < lineH * 0.85
            let similarLeftMargin = abs(curr.box.minX - prev.box.minX) < max(lineH * 1.4, 0.045)
            let prevReachedWrapEdge = prev.box.maxX >= maxRightEdge - max(lineH * 3.5, 0.12)
            let prevEndsSentence = endsWithHardTerminator(prev.text)
            let currStartsListOrCode = startsWithListOrCode(curr.text)

            if closeVertically && similarLeftMargin && prevReachedWrapEdge && !prevEndsSentence && !currStartsListOrCode {
                output = smartJoin(output, curr.text)
            } else {
                output += "\n" + curr.text
            }
        }
        return output
    }

    private static func smartJoin(_ left: String, _ right: String) -> String {
        guard let lastScalar = left.unicodeScalars.last,
              let firstScalar = right.unicodeScalars.first else {
            return left + right
        }
        // Fix hyphenated English line wraps: "perform-" + "ance" -> "performance"
        if left.hasSuffix("-") && !left.hasSuffix("--") && CharacterSet.letters.contains(firstScalar) && firstScalar.value < 0x0250 {
            return String(left.dropLast()) + right
        }
        if isCJK(lastScalar) && isCJK(firstScalar) {
            return left + right
        }
        return left + " " + right
    }

    private static func isCJK(_ s: UnicodeScalar) -> Bool {
        let v = s.value
        return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) ||
               (0x3000...0x30FF).contains(v) || (0xFF00...0xFFEF).contains(v)
    }

    private static func endsWithHardTerminator(_ s: String) -> Bool {
        guard let last = s.last else { return false }
        return "。！？!?;；：:{}".contains(last)
    }

    private static func startsWithListOrCode(_ s: String) -> Bool {
        let prefixes = ["- ", "• ", "* ", "· ", "//", "/*", "#", "> ", "$ ", "func ", "class ", "struct ", "let ", "var ", "import ", "def ", "const ", "return "]
        if prefixes.contains(where: { s.hasPrefix($0) }) { return true }
        // Numbered list: "1. ", "2) "
        if s.range(of: #"^\d+[\.\)]\s"#, options: .regularExpression) != nil { return true }
        return false
    }

    private static func median(_ values: [CGFloat]) -> CGFloat {
        guard !values.isEmpty else { return 0.02 }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }
}
