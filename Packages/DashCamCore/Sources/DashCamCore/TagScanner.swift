import Foundation

/// Reads the camera's flat XML by tag name, ignoring letter case. The replies carry no attributes and no nested
/// tags of the same name, and a firmware is free to send a prolog a strict XML parser refuses.
struct TagScanner {
    private let bytes: [UInt8]

    init(_ data: Data) {
        bytes = [UInt8](data)
    }

    var all: Range<Int> { 0..<bytes.count }

    /// The inner ranges of every `<tag>…</tag>` inside `range`, in document order.
    func contents(of tag: String, in range: Range<Int>) -> [Range<Int>] {
        let open = Self.pattern("<\(tag)>")
        let close = Self.pattern("</\(tag)>")
        var found: [Range<Int>] = []
        var position = range.lowerBound
        while let start = index(of: open, from: position, to: range.upperBound) {
            let inner = start + open.count
            guard let end = index(of: close, from: inner, to: range.upperBound) else { break }
            found.append(inner..<end)
            position = end + close.count
        }
        return found
    }

    func firstContent(of tag: String, in range: Range<Int>) -> Range<Int>? {
        let open = Self.pattern("<\(tag)>")
        guard let start = index(of: open, from: range.lowerBound, to: range.upperBound) else { return nil }
        let inner = start + open.count
        guard let end = index(of: Self.pattern("</\(tag)>"), from: inner, to: range.upperBound) else { return nil }
        return inner..<end
    }

    /// Whether `<tag` opens anywhere, with or without a closing counterpart (`<LIST/>`, `<LIST>`).
    func mentions(_ tag: String) -> Bool {
        index(of: Self.pattern("<\(tag)"), from: 0, to: bytes.count) != nil
    }

    func text(_ range: Range<Int>) -> String {
        let raw = String(decoding: bytes[range], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.contains("&") else { return raw }
        return raw
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    func text(of tag: String, in range: Range<Int>) -> String? {
        firstContent(of: tag, in: range).map { text($0) }
    }

    private static func pattern(_ text: String) -> [UInt8] {
        text.utf8.map(lowercased)
    }

    private static func lowercased(_ byte: UInt8) -> UInt8 {
        (0x41...0x5A).contains(byte) ? byte + 0x20 : byte
    }

    private func index(of pattern: [UInt8], from start: Int, to end: Int) -> Int? {
        guard !pattern.isEmpty, end - start >= pattern.count else { return nil }
        let last = end - pattern.count
        var position = start
        while position <= last {
            var matched = 0
            while matched < pattern.count, Self.lowercased(bytes[position + matched]) == pattern[matched] {
                matched += 1
            }
            if matched == pattern.count { return position }
            position += 1
        }
        return nil
    }
}
