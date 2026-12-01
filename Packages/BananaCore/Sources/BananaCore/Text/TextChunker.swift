import Foundation

/// Splits long text into chunks that a small local model can translate reliably.
public enum TextChunker {
    public struct Chunk: Equatable, Sendable {
        public let text: String
        /// Whitespace that followed the chunk in the source; re-emitted between translations.
        public let separator: String
    }

    public static func chunks(_ text: String, limit: Int) -> [Chunk] {
        precondition(limit > 0)
        var result: [Chunk] = []
        for (paragraph, separator) in paragraphs(text) {
            let pieces = paragraph.count <= limit ? [paragraph] : split(paragraph, limit: limit)
            for (index, piece) in pieces.enumerated() {
                result.append(Chunk(text: piece, separator: index == pieces.count - 1 ? separator : " "))
            }
        }
        return result
    }

    /// Paragraphs with the newline run that followed each of them.
    static func paragraphs(_ text: String) -> [(String, String)] {
        var result: [(String, String)] = []
        var current = "", separator = ""
        for character in text {
            if character.isNewline {
                separator.append(character)
            } else {
                if !separator.isEmpty {
                    if !current.isEmpty { result.append((current, separator)) }
                    current = ""
                    separator = ""
                }
                current.append(character)
            }
        }
        if !current.isEmpty { result.append((current, "")) }
        return result
    }

    /// Greedy sentence packing; a single over-long sentence is hard-cut.
    static func split(_ paragraph: String, limit: Int) -> [String] {
        var sentences: [String] = []
        paragraph.enumerateSubstrings(in: paragraph.startIndex..., options: [.bySentences]) { _, range, enclosing, _ in
            sentences.append(String(paragraph[enclosing.lowerBound..<enclosing.upperBound]))
            _ = range
        }
        if sentences.isEmpty { sentences = [paragraph] }
        var result: [String] = []
        var current = ""
        func flush() {
            let trimmed = current.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { result.append(trimmed) }
            current = ""
        }
        for sentence in sentences {
            if current.count + sentence.count > limit { flush() }
            if sentence.count > limit {
                var rest = Substring(sentence)
                while rest.count > limit {
                    result.append(String(rest.prefix(limit)))
                    rest = rest.dropFirst(limit)
                }
                current = String(rest)
            } else {
                current += sentence
            }
        }
        flush()
        return result
    }
}
