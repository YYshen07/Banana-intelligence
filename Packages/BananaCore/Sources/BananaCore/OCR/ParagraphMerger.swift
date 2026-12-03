import CoreGraphics
import Foundation

/// One recognized line. `box` is normalized (0...1) with the origin at the bottom-left, as Vision reports it.
public struct OCRLine: Equatable, Sendable, Codable {
    public let text: String
    public let box: CGRect

    public init(text: String, box: CGRect) {
        self.text = text
        self.box = box
    }
}

/// Rebuilds paragraphs from OCR lines so hard line wraps do not break sentences for the translator.
public enum ParagraphMerger {
    public static func merge(_ lines: [OCRLine]) -> String {
        let rows = groupIntoRows(lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty })
        var paragraphs: [String] = []
        var current = ""
        var previous: OCRLine?
        for row in rows {
            if let last = previous, startsNewParagraph(previous: last, next: row) {
                paragraphs.append(current)
                current = ""
            }
            current = join(current, row.text)
            previous = row
        }
        if !current.isEmpty { paragraphs.append(current) }
        return paragraphs.joined(separator: "\n")
    }

    /// Top-to-bottom reading order; fragments on the same visual row are joined left-to-right.
    static func groupIntoRows(_ lines: [OCRLine]) -> [OCRLine] {
        let sorted = lines.sorted { $0.box.midY > $1.box.midY }
        var rows: [[OCRLine]] = []
        for line in sorted {
            if let anchor = rows.last?.first, abs(anchor.box.midY - line.box.midY) < min(anchor.box.height, line.box.height) * 0.5 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.map { row in
            let ordered = row.sorted { $0.box.minX < $1.box.minX }
            let box = ordered.dropFirst().reduce(ordered[0].box) { $0.union($1.box) }
            return OCRLine(text: ordered.map(\.text).joined(separator: " "), box: box)
        }
    }

    static func startsNewParagraph(previous: OCRLine, next: OCRLine) -> Bool {
        let height = max(previous.box.height, next.box.height)
        let gap = previous.box.minY - next.box.maxY
        if gap > height * 0.7 { return true }
        // A clearly different text size is a heading / caption boundary.
        let ratio = previous.box.height / max(next.box.height, 0.0001)
        if ratio > 1.4 || ratio < 0.7 { return true }
        // The previous line ended early: its paragraph is over.
        if previous.box.maxX < next.box.maxX - height * 4 && endsSentence(previous.text) { return true }
        // Indented first line or list item.
        if next.box.minX > previous.box.minX + height * 1.5 { return true }
        return isListItem(next.text)
    }

    static func endsSentence(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespaces).last else { return false }
        return ".!?。！？:：;；".contains(last)
    }

    static func isListItem(_ text: String) -> Bool {
        text.range(of: #"^\s*([•·\-–—*▪◦]|\d{1,2}[.)、]|[a-zA-Z][.)])\s"#, options: .regularExpression) != nil
    }

    /// Joins wrapped lines: no space between CJK, de-hyphenate Latin words split across lines.
    static func join(_ head: String, _ tail: String) -> String {
        let tail = tail.trimmingCharacters(in: .whitespaces)
        guard let last = head.last, let first = tail.first else { return head + tail }
        if last == "-", head.dropLast().last?.isLetter == true, first.isLowercase {
            return String(head.dropLast()) + tail
        }
        if isCJK(last) || isCJK(first) { return head + tail }
        return head + " " + tail
    }

    static func isCJK(_ character: Character) -> Bool {
        character.unicodeScalars.contains {
            (0x2E80...0x9FFF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value)
                || (0xF900...0xFAFF).contains($0.value) || (0xFF00...0xFFEF).contains($0.value)
        }
    }
}
